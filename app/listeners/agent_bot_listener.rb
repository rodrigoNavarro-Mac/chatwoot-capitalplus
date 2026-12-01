class AgentBotListener < BaseListener
  def conversation_resolved(event)
    conversation = extract_conversation_and_account(event)[0]
    inbox = conversation.inbox
    event_name = __method__.to_s
    payload = conversation.webhook_data.merge(event: event_name)
    agent_bots_for(inbox, conversation).each { |agent_bot| process_webhook_bot_event(agent_bot, payload) }
  end

  def conversation_opened(event)
    conversation = extract_conversation_and_account(event)[0]
    inbox = conversation.inbox
    event_name = __method__.to_s
    payload = conversation.webhook_data.merge(event: event_name)
    agent_bots_for(inbox, conversation).each { |agent_bot| process_webhook_bot_event(agent_bot, payload) }
  end

  def conversation_status_changed(event)
    conversation = extract_conversation_and_account(event)[0]
    changed_attributes = extract_changed_attributes(event)
    inbox = conversation.inbox
    event_name = __method__.to_s
    payload = conversation.webhook_data.merge(event: event_name, changed_attributes: changed_attributes)
    agent_bots_for(inbox, conversation).each { |agent_bot| process_webhook_bot_event(agent_bot, payload) }
  end

  def conversation_updated(event)
    conversation = extract_conversation_and_account(event)[0]
    changed_attributes = extract_changed_attributes(event)
    inbox = conversation.inbox
    event_name = __method__.to_s
    payload = conversation.webhook_data.merge(event: event_name, changed_attributes: changed_attributes)
    agent_bots_for(inbox, conversation).each { |agent_bot| process_webhook_bot_event(agent_bot, payload) }
  end

  def message_created(event)
    message = extract_message_and_account(event)[0]
    inbox = message.inbox

    return if private_note_command?(message) && handle_private_note_command(message)

    return unless message.webhook_sendable?

    method_name = __method__.to_s
    agent_bots_for(inbox, message.conversation).each { |agent_bot| process_message_event(method_name, agent_bot, message, event) }
  end

  def message_updated(event)
    message = extract_message_and_account(event)[0]
    inbox = message.inbox
    return unless message.webhook_sendable?

    method_name = __method__.to_s
    agent_bots_for(inbox, message.conversation).each { |agent_bot| process_message_event(method_name, agent_bot, message, event) }
  end

  def webwidget_triggered(event)
    contact_inbox = event.data[:contact_inbox]
    inbox = contact_inbox.inbox
    event_name = __method__.to_s
    payload = contact_inbox.webhook_data.merge(event: event_name)
    payload[:event_info] = event.data[:event_info]
    agent_bots_for(inbox).each { |agent_bot| process_webhook_bot_event(agent_bot, payload) }
  end

  private

  def agent_bots_for(inbox, conversation = nil)
    bots = [active_inbox_agent_bot(inbox)]
    bots << conversation.ai_assignee if conversation&.assignee_type == 'AgentBot'

    bots.compact.uniq
  end

  def active_inbox_agent_bot(inbox)
    return unless inbox.agent_bot_inbox&.active?

    inbox.agent_bot
  end

  def process_message_event(method_name, agent_bot, message, _event)
    payload = message.webhook_data.merge(event: method_name)

    if agent_bot.internal_flow?
      AgentBots::InternalFlowJob.perform_later(agent_bot.id, payload)
    else
      process_webhook_bot_event(agent_bot, payload)
    end
  end

  def process_webhook_bot_event(agent_bot, payload)
    return if agent_bot.outgoing_url.blank?

    AgentBots::WebhookJob.perform_later(agent_bot.outgoing_url, payload, :agent_bot_webhook,
                                        secret: agent_bot.secret, delivery_id: SecureRandom.uuid)
  end

  def private_note_command?(message)
    message.private? && message.sender_type == 'User'
  end

  # Comandos que los asesores escriben como nota privada. Devuelve true si el mensaje era un comando.
  def handle_private_note_command(message)
    cmd = message.content.to_s.strip
    case cmd
    when '/reset-1', '/reset-2'
      agent_bots_for(message.inbox, message.conversation).each do |bot|
        apply_bot_reset(message.conversation, cmd) if bot.internal_flow?
      end
    when '/ia'
      return_conversation_to_captain(message.conversation)
    else
      return false
    end
    true
  end

  # Nota privada `/ia` de un asesor: devuelve la conversación al asistente de Captain del inbox
  # (p. ej. para que siga atendiendo de noche). Sin asistente configurado no hace nada.
  def return_conversation_to_captain(conversation)
    assistant = conversation.inbox.try(:captain_assistant)
    return if assistant.blank?

    conversation.update!(status: :pending, assignee: nil, ai_assignee: assistant)
    Rails.logger.info("[AgentBotListener] /ia en conv ##{conversation.id} → regresa a Captain (#{assistant.id})")
  end

  def apply_bot_reset(conversation, command)
    zoho_found = command == '/reset-2'
    clean_attrs = conversation.custom_attributes.reject { |k, _| k.to_s.start_with?('_') }
    conversation.update!(custom_attributes: clean_attrs.merge('_debug_zoho_found' => zoho_found))
    Rails.logger.info("[InternalFlow] #{command} en conv ##{conversation.id} → _debug_zoho_found=#{zoho_found}")
  end
end
