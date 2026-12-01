# Busca al contacto de una conversación en Zoho (Lead o Contact) y, si existe, guarda su nombre,
# email y móvil en la conversación (`nombre`, `email_lead`, `mobile_lead`) y actualiza el nombre
# del contacto. Lo usan el bot de flujos (`zoho_check`) y Captain al primer mensaje.
class AgentBots::ZohoLeadLookupService
  def initialize(conversation)
    @conversation = conversation
  end

  def zoho_hook
    @zoho_hook ||= Integrations::Hook.find_by(account: @conversation.account, app_id: 'zoho_crm', status: 'enabled')
  end

  # Devuelve el registro de Zoho (Hash) o nil.
  def fetch_record
    return nil unless zoho_hook

    find_by_linked_id || search_by_contact_data
  rescue StandardError => e
    Rails.logger.error("[ZohoLeadLookup] Zoho fetch error for conv ##{@conversation.id}: #{e.message}")
    nil
  end

  def enrich(record)
    return unless record.is_a?(Hash)

    enriched = enrichment_attributes(record)
    return if enriched.empty?

    @conversation.update!(custom_attributes: @conversation.custom_attributes.merge(enriched))
    Rails.logger.info("[ZohoLeadLookup] conv ##{@conversation.id} enriched from Zoho: #{enriched.keys.inspect}")
    AgentBots::LeadCaptureService.sync_contact_name(@conversation.contact, enriched['nombre']) if enriched['nombre'].present?
  end

  # Busca y enriquece. Devuelve true si el lead existe en Zoho.
  def perform
    record = fetch_record
    enrich(record)
    record.present?
  end

  private

  def contact
    @conversation.contact
  end

  def find_by_linked_id
    ext = contact.additional_attributes&.dig('external')
    zoho_id = ext&.dig('zoho_id')
    return if zoho_id.blank?

    client_for(ext&.dig('zoho_module')).find(zoho_id)
  end

  def search_by_contact_data
    leads = Crm::Zoho::Api::LeadsClient.new(zoho_hook).search(phone: contact.phone_number, email: contact.email)
    return leads.first if leads.any?

    Crm::Zoho::Api::ContactsClient.new(zoho_hook).search(phone: contact.phone_number, email: contact.email).first
  end

  def client_for(zoho_module)
    zoho_module == 'Contacts' ? Crm::Zoho::Api::ContactsClient.new(zoho_hook) : Crm::Zoho::Api::LeadsClient.new(zoho_hook)
  end

  def enrichment_attributes(record)
    nombre = [record['First_Name'].to_s.strip, record['Last_Name'].to_s.strip].compact_blank.join(' ')

    {}.tap do |enriched|
      enriched['nombre'] = nombre if nombre.present?
      enriched['email_lead'] = record['Email'].to_s if record['Email'].present?
      enriched['mobile_lead'] = record['Mobile'].to_s if record['Mobile'].present?
    end
  end
end
