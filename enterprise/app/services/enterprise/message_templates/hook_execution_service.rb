module Enterprise::MessageTemplates::HookExecutionService
  def trigger_templates
    super
    return unless captain_conversation_message?

    # Eligibility is demand-level: every inbound customer message in a
    # Captain-connected inbox counts, including conversations a human grabbed
    # first or that arrive while the account is over its usage limit —
    # otherwise the coverage denominator only ever contains conversations
    # Captain was already about to answer.
    track_captain_eligibility
    return unless conversation.pending?
    return perform_handoff unless inbox.captain_active?
    return perform_response_window_handoff if response_window_closed_for_sales_assistant?

    Captain::Conversation::ResponseSchedulerService.new(message: message).perform
  end

  def should_send_greeting?
    return false if captain_handling_conversation?

    super
  end

  def should_send_out_of_office_message?
    return false if captain_handling_conversation?

    super
  end

  def should_send_email_collect?
    return false if captain_handling_conversation?

    super
  end

  private

  def track_captain_eligibility
    Captain::ConversationOutcomeTracker.new(
      conversation: conversation,
      assistant: inbox.captain_assistant
    ).record_eligibility(at: message.created_at)
  end

  def captain_conversation_message?
    message.captain_response_triggering? && captain_assistant_configured? && !inbox.external_bot_active?
  end

  def perform_handoff
    Rails.logger.info("Captain limit exceeded, performing handoff mid-conversation for conversation: #{conversation.id}")
    conversation.messages.create!(
      message_type: :outgoing,
      account_id: conversation.account.id,
      inbox_id: conversation.inbox.id,
      content: 'Transferring to another agent for further assistance.'
    )
    conversation.bot_handoff!
    Captain::ConversationEvents.handed_off(
      conversation: conversation,
      assistant: inbox.captain_assistant,
      source: Captain::ConversationEvents::Sources::USAGE_LIMIT,
      reason_category: :usage_limit,
      at: Time.current
    )
    send_out_of_office_message_after_handoff
  end

  # La ventana de respuesta del asistente (p. ej. solo fuera de horario) solo se evalúa al crear o
  # reabrir la conversación; upstream deja que Captain siga contestando aunque la ventana se cierre.
  # Los asistentes de ventas (los que atienden un desarrollo, en reemplazo del bot de flujos) sí pasan
  # la plática a los asesores en cuanto empieza el horario laboral, igual que hacía el bot.
  def response_window_closed_for_sales_assistant?
    assistant = inbox.captain_assistant
    Captain::Development.exists?(assistant_id: assistant.id) && !assistant.available_now?(conversation)
  end

  def perform_response_window_handoff
    Rails.logger.info("Captain response window closed, handing off conversation: #{conversation.id}")
    conversation.messages.create!(
      message_type: :outgoing, private: true, account_id: conversation.account.id, inbox_id: conversation.inbox.id,
      sender: inbox.captain_assistant, content: 'Fuera de la ventana de atención del asistente: pasa a asesores.'
    )
    conversation.bot_handoff!
    Captain::ConversationEvents.handed_off(
      conversation: conversation, assistant: inbox.captain_assistant,
      source: Captain::ConversationEvents::Sources::TIME_BASED, reason_category: nil, at: Time.current
    )
  end

  def send_out_of_office_message_after_handoff
    # Campaign conversations should never receive OOO templates — the campaign itself
    # serves as the initial outreach, and OOO would be confusing in that context.
    return if conversation.campaign.present?

    ::MessageTemplates::Template::OutOfOffice.perform_if_applicable(conversation)
  end

  def captain_handling_conversation?
    conversation.pending? && captain_assistant_configured?
  end

  def captain_assistant_configured?
    inbox.captain_assistant.present?
  end
end
