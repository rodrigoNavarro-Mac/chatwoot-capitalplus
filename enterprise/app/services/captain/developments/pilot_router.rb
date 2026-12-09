# Piloto de Captain sobre un inbox que sigue con su bot de flujos: si quien escribe está en la lista
# de teléfonos piloto de la ficha, el mensaje lo contesta el asistente de la ficha en lugar del flujo.
# No se crea el CaptainInbox (eso cambiaría el comportamiento de todas las conversaciones del inbox:
# auto-resolución, FAQs al resolver, etc.); solo se desvían las conversaciones piloto.
#
# Los teléfonos piloto son para probar al agente: los atiende a cualquier hora (sin importar la ventana
# de respuesta del asistente) y, si la conversación ya había pasado a un asesor, el agente la retoma.
#
# Al entrar al agente (o al retomarla) la conversación empieza con historial limpio: el agente no ve los
# menús, plantillas y handoffs viejos del bot de flujos, que lo confundían (p. ej. "3️⃣ Hablar con un asesor").
#
# Devuelve true si el mensaje quedó en manos de Captain (el flujo no debe procesarlo).
class Captain::Developments::PilotRouter
  def self.route(agent_bot, message)
    new(agent_bot, message).route
  end

  def initialize(agent_bot, message)
    @agent_bot = agent_bot
    @message = message
    @conversation = message.conversation
  end

  def route
    return false unless pilot_conversation?

    fresh_start = !@conversation.pending? || history_start_id.blank?
    retake_conversation unless @conversation.pending?
    start_history_here if fresh_start
    Rails.logger.info("[Captain::Developments::PilotRouter] conv ##{@conversation.id} → asistente #{assistant.id}")
    Captain::Conversation::ResponseSchedulerService.new(message: @message, assistant: assistant).perform
    true
  end

  private

  def development
    @development ||= @agent_bot.captain_development
  end

  def assistant
    development.assistant
  end

  def pilot_conversation?
    pilot_development? && development.pilot_contact?(@conversation.contact) &&
      @conversation.account.feature_enabled?('captain_integration')
  end

  def pilot_development?
    development.present? && development.active? && development.assistant.present?
  end

  def history_start_id
    @conversation.additional_attributes.to_h[Captain::Conversation::MessageHistoryBuilderService::HISTORY_START_KEY]
  end

  def start_history_here
    key = Captain::Conversation::MessageHistoryBuilderService::HISTORY_START_KEY
    @conversation.update!(additional_attributes: @conversation.additional_attributes.to_h.merge(key => @message.id))
  end

  # La conversación piloto estaba con un asesor (handoff) o cerrada: el agente la vuelve a tomar.
  def retake_conversation
    @conversation.update!(status: :pending, assignee: nil)
    @conversation.messages.create!(
      message_type: :outgoing, private: true, account_id: @conversation.account_id, inbox_id: @conversation.inbox_id,
      sender: assistant, content: '🤖 Número piloto: el agente retoma la conversación.'
    )
  end
end
