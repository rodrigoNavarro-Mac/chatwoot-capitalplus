# Baja explícita del cliente: lo marca Descartado en Zoho, lo excluye de campañas, se despide y
# resuelve la conversación (mismo comportamiento que la palabra "baja" en el bot de flujos).
class Captain::Tools::RegisterOptOutTool < Captain::Tools::BasePublicTool
  description 'Register that the customer explicitly asked to stop receiving messages or clearly said they are ' \
              'not interested anymore (e.g. "ya no me interesa", "no me escriban", "baja"). Do NOT use it when they ' \
              'only hesitate or say they will think about it. It sends the goodbye message itself and closes the conversation.'

  def perform(tool_context)
    conversation = find_conversation(tool_context.state)
    return failure_result('Conversation not found', tool_context.state) unless conversation

    AgentBots::OptOutService.new(conversation, sender: @assistant, farewell: farewell_message(conversation)).perform
    tool_context.state[:captain_opt_out_completed] = true
    log_tool_usage('opt_out', conversation_id: conversation.id)
    'Opt-out registered, goodbye message sent and conversation closed. Do not send any other message.'
  end

  private

  def farewell_message(conversation)
    bot_config = conversation.inbox.agent_bot&.bot_config
    message = bot_config.to_h.dig('baja', 'message')
    message.presence && AgentBots::MessageInterpolator.call(message, config: bot_config.with_indifferent_access, conversation: conversation)
  end
end
