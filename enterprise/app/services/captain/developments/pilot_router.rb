# Piloto de Captain sobre un inbox que sigue con su bot de flujos: si quien escribe está en la lista
# de teléfonos piloto de la ficha, el mensaje lo contesta el asistente de la ficha en lugar del flujo.
# No se crea el CaptainInbox (eso cambiaría el comportamiento de todas las conversaciones del inbox:
# auto-resolución, FAQs al resolver, etc.); solo se desvían las conversaciones piloto.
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
    # En horario laboral el flujo pasa la conversación a los asesores; se le deja hacerlo.
    return false unless assistant.available_now?(@conversation)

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
      @conversation.account.feature_enabled?('captain_integration') && @conversation.pending? && !human_replied?
  end

  def pilot_development?
    development.present? && development.active? && development.assistant.present?
  end

  # Si un asesor ya contestó en la conversación, el bot no se mete.
  def human_replied?
    @conversation.messages.outgoing.exists?(private: false, sender_type: 'User')
  end
end
