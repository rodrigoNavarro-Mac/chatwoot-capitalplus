# Vence una pregunta al equipo que no se respondió a tiempo. Si el agente sigue atendiendo la
# conversación, la pasa a un asesor (con el mensaje de handoff del asistente) para que el cliente
# no se quede esperando. Una respuesta que llegue después se acepta igual (AnswerService la deja
# como FAQ y como nota para el asesor).
class Captain::TeamQuestions::TimeoutJob < ApplicationJob
  queue_as :default
  discard_on ActiveJob::DeserializationError

  DEFAULT_HANDOFF_MESSAGE = 'Te comunico con uno de nuestros asesores, en cuanto pueda te escribe 🙂'.freeze

  def perform(team_question)
    expired = team_question.with_lock do
      next false unless team_question.pending? && team_question.expires_at <= Time.current

      team_question.update!(status: :expired)
      true
    end
    return unless expired

    hand_off(team_question)
  end

  private

  def hand_off(team_question)
    conversation = team_question.conversation
    assistant = team_question.assistant
    handed_off = conversation.with_lock do
      next false unless conversation.pending?

      conversation.messages.create!(
        message_type: :outgoing, private: true, account_id: conversation.account_id, inbox_id: conversation.inbox_id,
        sender: assistant, content: "⌛ El equipo no respondió a tiempo en Cliq: \"#{team_question.question}\". Pasa a un asesor."
      )
      conversation.bot_handoff!(dispatch_event: false)
      true
    end
    return unless handed_off

    conversation.dispatch_bot_handoff_event
    return unless conversation.can_reply?

    conversation.messages.create!(
      message_type: :outgoing, account_id: conversation.account_id, inbox_id: conversation.inbox_id,
      sender: assistant, content: assistant.config['handoff_message'].presence || DEFAULT_HANDOFF_MESSAGE
    )
  end
end
