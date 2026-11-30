require 'csv'

class Whatsapp::OneoffCampaignService
  VirtualContact = Struct.new(:name, :phone_number, :email, :custom_attributes)

  pattr_initialize [:campaign!]

  def perform
    validate_campaign!
    case campaign.audience_type
    when 'csv' then schedule_contacts_from_csv
    when 'segment' then schedule_contacts(segment_contacts)
    else schedule_contacts(labeled_contacts)
    end
    campaign.completed!
  end

  # Called by Campaigns::SendCampaignContactJob (label-based) — returns WA message ID or nil
  def send_to_contact(contact)
    return if contact.phone_number.blank?
    return if campaign.template_params.blank?

    variant = variant_picker.for_phone(contact.phone_number)
    processed_template_params = process_liquid_template_params(contact, variant.template_params)
    return if processed_template_params.nil?

    send_and_record_labels(contact, processed_template_params, variant)
  rescue StandardError => e
    Rails.logger.error "Failed to send campaign #{campaign.id} to contact #{contact.try(:name)}: #{e.message}"
    nil
  end

  # Called by Campaigns::SendCampaignContactJob (CSV-based) — returns WA message ID or nil
  def send_to_csv_contact(contact_data)
    raw_phone = contact_data['phone_number'].presence || contact_data['phone'].presence
    return if raw_phone.blank?
    return if campaign.template_params.blank?

    phone = Whatsapp::CsvContactPhoneNormalizer.new(inbox: inbox).normalize(raw_phone)
    send_and_record_csv(build_virtual_contact(contact_data, phone))
  rescue StandardError => e
    Rails.logger.error "Failed to send CSV campaign #{campaign.id} to #{contact_data['phone_number']}: #{e.message}"
    nil
  end

  private

  delegate :inbox, to: :campaign
  delegate :channel, to: :inbox

  def validate_campaign_type!
    raise "Invalid campaign #{campaign.id}" unless whatsapp_campaign? && campaign.one_off?
  end

  def whatsapp_campaign?
    campaign.inbox.inbox_type == 'Whatsapp'
  end

  def validate_campaign_status!
    raise 'Completed Campaign' if campaign.completed?
  end

  def validate_provider!
    raise 'WhatsApp Cloud provider required' unless whatsapp_cloud_channel?
  end

  def validate_feature_flag!
    # Upstream (v4.20) deprecated the `whatsapp_campaign` flag; WhatsApp campaigns now hang off `campaigns`
    raise 'WhatsApp campaigns feature not enabled' unless campaign.account.feature_enabled?(:campaigns)
  end

  def whatsapp_cloud_channel?
    channel.is_a?(Channel::Whatsapp) && channel.provider == 'whatsapp_cloud'
  end

  def validate_campaign!
    validate_campaign_type!
    validate_campaign_status!
    validate_provider!
    validate_feature_flag!
  end

  def labeled_contacts
    audience_label_ids = campaign.audience.select { |audience| audience['type'] == 'Label' }.pluck('id')
    audience_labels = campaign.account.labels.where(id: audience_label_ids).pluck(:title)
    campaign.account.contacts.tagged_with(audience_labels, any: true)
  end

  # Saved contact segment, evaluated when the campaign fires so it picks up whoever matches at that
  # moment (e.g. "hasn't replied in 30 days") -- see Campaigns::SegmentAudience
  def segment_contacts
    audience = Campaigns::SegmentAudience.new(account: campaign.account, segment_id: campaign.audience_segment_id,
                                              include_ids: campaign.audience_contact_ids('Contact'),
                                              exclude_ids: campaign.audience_contact_ids('ExcludedContact'))
    log_segment_error('not found, skipping scheduling') if audience.segment.nil?
    audience.contacts
  rescue CustomExceptions::Base => e
    # A segment saved before a filter key/operator changed can become invalid; don't leave the campaign stuck in processing
    log_segment_error("is invalid: #{e.message}")
    campaign.account.contacts.none
  end

  def log_segment_error(reason)
    Rails.logger.error "Campaign #{campaign.id}: contact segment #{campaign.audience_segment_id.inspect} #{reason}"
  end

  def schedule_contacts(audience_contacts)
    contacts = audience_contacts.where("(contacts.additional_attributes->>'wa_valid') IS DISTINCT FROM 'false'")
    already_sent_contact_ids = load_already_sent_contact_ids

    campaign.update!(audience_count: contacts.count)
    Rails.logger.info "Scheduling #{contacts.count} contacts for campaign #{campaign.id}"

    current_time = advance_to_window(Time.current)
    contacts.each do |contact|
      next if already_sent_contact_ids.include?(contact.id)

      current_time = schedule_labeled_contact(contact, current_time)
    end

    Rails.logger.info "Campaign #{campaign.id}: last message scheduled at #{current_time}"
  end

  def schedule_labeled_contact(contact, current_time)
    return current_time if blocked_recipient?(contact.phone_number)

    Campaigns::SendCampaignContactJob.set(wait_until: current_time).perform_later(campaign.id, contact.id)
    advance_to_window(current_time + next_send_delay.seconds)
  end

  # rubocop:disable Metrics/AbcSize
  def schedule_contacts_from_csv
    unless campaign.csv_audience.attached?
      Rails.logger.error "Campaign #{campaign.id}: no CSV file attached, skipping scheduling"
      return
    end

    rows = parse_csv_rows
    invalid_phones = load_invalid_phones
    already_sent_phones = load_already_sent_phones

    campaign.update!(audience_count: rows.size)
    Rails.logger.info "Scheduling #{rows.size} CSV rows for campaign #{campaign.id}"

    current_time = advance_to_window(Time.current)
    rows.each do |row|
      current_time = schedule_csv_row(row, invalid_phones, already_sent_phones, current_time)
    end

    Rails.logger.info "Campaign #{campaign.id}: last CSV message scheduled at #{current_time}"
  end
  # rubocop:enable Metrics/AbcSize

  def schedule_csv_row(row, invalid_phones, already_sent_phones, current_time)
    raw_phone = row['phone_number'].presence || row['phone'].presence
    return current_time if raw_phone.blank?

    phone = Whatsapp::CsvContactPhoneNormalizer.new(inbox: inbox).normalize(raw_phone)
    return current_time if invalid_phones.include?(phone) || already_sent_phones.include?(phone)
    return current_time if blocked_recipient?(phone)

    row_args = [campaign.id, nil, row.merge('phone_number' => phone, 'phone' => phone)]
    Campaigns::SendCampaignContactJob.set(wait_until: current_time).perform_later(*row_args)
    advance_to_window(current_time + next_send_delay.seconds)
  end

  # Opt-outs and phones still in the 14-day cross-campaign cooldown (see Campaigns::RecipientEligibility)
  def blocked_recipient?(phone)
    blocked = recipient_eligibility.blocked_keys.include?(Campaigns::RecipientEligibility.phone_key(phone))
    Rails.logger.info "Campaign #{campaign.id}: skipping #{phone} (opted out or in cooldown)" if blocked
    blocked
  end

  def recipient_eligibility
    @recipient_eligibility ||= Campaigns::RecipientEligibility.new(campaign: campaign)
  end

  def next_send_delay
    rand(campaign.delay_min_seconds..campaign.delay_max_seconds)
  end

  # A blank source_id means the send attempt never actually reached Meta (recorded as
  # 'failed' at send time), so those are safe to retry. Anything with a source_id already
  # went out as a real WhatsApp message and must not be sent again if the campaign gets
  # re-run (e.g. reactivated after being paused).
  def load_already_sent_phones
    campaign.campaign_message_deliveries.where(audience_type: 'csv').where.not(source_id: nil).pluck(:phone_number).to_set
  end

  def load_already_sent_contact_ids
    campaign.campaign_message_deliveries.where(audience_type: 'labels').where.not(source_id: nil).pluck(:contact_id).to_set
  end

  def parse_csv_rows
    raw = campaign.csv_audience.download         # ASCII-8BIT binary
    raw.sub!(/\A\xEF\xBB\xBF/n, '')            # strip UTF-8 BOM while still binary
    raw.force_encoding('UTF-8')
    raw = raw.encode('UTF-8', 'UTF-8', invalid: :replace, undef: :replace, replace: '') unless raw.valid_encoding?

    CSV.parse(raw, headers: true).map(&:to_h)
  rescue StandardError => e
    Rails.logger.error "Failed to parse CSV for campaign #{campaign.id}: #{e.message}"
    []
  end

  def load_invalid_phones
    key = format(Redis::RedisKeys::WA_INVALID_PHONES, account_id: campaign.account_id)
    Redis::Alfred.with { |conn| conn.smembers(key) }.to_set
  rescue StandardError
    Set.new
  end

  def build_virtual_contact(data, phone)
    reserved_keys = %w[phone_number phone name email]
    extra_attrs = data.reject { |k, _| reserved_keys.include?(k.to_s) }
    VirtualContact.new(
      data['name'].presence || phone,
      phone,
      data['email'],
      extra_attrs
    )
  end

  def advance_to_window(time)
    Campaigns::SendWindow.advance_to_window(campaign, time)
  end

  def process_liquid_template_params(contact, template_params)
    liquid_processor = Whatsapp::LiquidTemplateProcessorService.new(campaign: campaign, contact: contact)
    processed_template_params = liquid_processor.process_template_params(template_params)

    Rails.logger.info "Skipping #{contact.try(:phone_number)} — liquid variables resolved to blank" if processed_template_params.nil?

    processed_template_params
  rescue StandardError => e
    Rails.logger.error "Failed to process liquid template for #{contact.try(:phone_number)}: #{e.message}"
    nil
  end

  def send_and_record_labels(contact, template_params, variant)
    message = labels_message_builder.build(contact, content: variant.message)
    return if message.nil?

    wa_message_id, send_error, error_code = send_whatsapp_template_message(
      to: contact.phone_number, template_params: template_params, message: message
    )
    delivery_recorder.record_labels_delivery(contact: contact, message: message, wa_message_id: wa_message_id, send_error: send_error,
                                             template_variant: variant.key)
    auto_pause_on_error(wa_message_id, error_code)
    wa_message_id
  end

  def send_and_record_csv(virtual_contact)
    phone = virtual_contact.phone_number
    variant = variant_picker.for_phone(phone)
    template_params = process_liquid_template_params(virtual_contact, variant.template_params)
    return if template_params.nil?

    wa_message_id, send_error, error_code = send_whatsapp_template_message(to: phone, template_params: template_params)
    delivery_recorder.record_csv_delivery(phone: phone, contact_name: virtual_contact.name, wa_message_id: wa_message_id, send_error: send_error,
                                          template_variant: variant.key)
    auto_pause_on_error(wa_message_id, error_code)
    wa_message_id
  end

  def auto_pause_on_error(wa_message_id, error_code)
    return if wa_message_id.present? || error_code.blank?

    Campaigns::AutoPauseService.new(campaign: campaign).check_error!(error_code)
  end

  # Returns [wa_message_id, send_error, error_code] — the error fields are only present when wa_message_id is nil
  def send_whatsapp_template_message(to:, template_params:, message: nil)
    processor = Whatsapp::TemplateProcessorService.new(
      channel: channel,
      template_params: template_params
    )

    name, namespace, lang_code, processed_parameters = processor.call
    return [nil, nil] if name.blank?

    provider = channel.provider_service
    template_info = { name: name, namespace: namespace, lang_code: lang_code, parameters: processed_parameters }
    wa_message_id = provider.send_template(to, template_info, message)
    [wa_message_id, provider.last_send_error, provider.last_api_error.to_h['code']]
  rescue StandardError => e
    Rails.logger.error "Failed to send WhatsApp template to #{to}: #{e.message}"
    Rails.logger.error e.backtrace.first(5).join("\n")
    [nil, e.message]
  end

  def labels_message_builder
    @labels_message_builder ||= Campaigns::LabelsMessageBuilder.new(campaign: campaign)
  end

  def delivery_recorder
    @delivery_recorder ||= Campaigns::MessageDeliveryRecorder.new(campaign: campaign)
  end

  def variant_picker
    @variant_picker ||= Campaigns::TemplateVariantPicker.new(campaign: campaign)
  end
end

# No se hace prepend_mod_with aqui a proposito: el modulo Enterprise
# (enterprise/app/services/enterprise/whatsapp/oneoff_campaign_service.rb) de upstream
# reemplaza por completo #perform con una version que no soporta campanas por CSV y que
# envia todos los mensajes de inmediato, sin el delay/ventana horaria de negocio que este
# servicio ya implementa. Queda pendiente integrar el tracking nuevo (CampaignRecipient)
# sin perder CSV ni el pacing -- ver memoria del proyecto.
# Desde v4.20 upstream envia por lotes con cursor (#perform_batch, Campaigns::SendWhatsappBatchJob)
# y tiene un job de rescate (Campaigns::RecoverWhatsappCampaignsJob). Este servicio no usa ese
# mecanismo; Enterprise::Campaign#starting_whatsapp_campaign? esta desactivado para que el
# rescate nunca tome estas campanas.
