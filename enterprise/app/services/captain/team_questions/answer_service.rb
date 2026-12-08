# Procesa la respuesta del equipo a una pregunta del agente (llega desde el formulario de Cliq).
#
# 1. Guarda la respuesta y quién respondió.
# 2. La guarda como FAQ aprobada del asistente, para que la próxima vez el agente la sepa.
# 3. La entrega: si el agente sigue atendiendo (conversación pending) y la ventana de WhatsApp está
#    abierta, se la manda al cliente como mensaje del agente; si no, deja una nota privada para el
#    asesor que tomó la conversación.
#
# Devuelve un Result con un texto corto para mostrar en Cliq.
class Captain::TeamQuestions::AnswerService
  Result = Struct.new(:status, :message, keyword_init: true) do
    def ok?
      status == :ok
    end
  end

  MAX_ANSWER_LENGTH = 2000
  MAX_QUESTION_LENGTH = 255

  # `question` es opcional: la corrección que hace el equipo a la pregunta antes de guardarla como FAQ.
  def initialize(team_question, answer:, answered_by: nil, question: nil)
    @team_question = team_question
    @answer = answer.to_s.strip
    @answered_by = answered_by.to_s.strip.presence
    @question = question.to_s.squish.truncate(MAX_QUESTION_LENGTH).presence
  end

  def perform
    return Result.new(status: :invalid, message: 'La respuesta está vacía.') if @answer.blank?
    return Result.new(status: :invalid, message: "La respuesta excede #{MAX_ANSWER_LENGTH} caracteres.") if @answer.length > MAX_ANSWER_LENGTH

    result = nil
    @team_question.with_lock do
      result = already_answered_result unless @team_question.answerable?
      next if result

      save_answer
      result = Result.new(status: :ok, message: deliver)
    end
    result
  end

  private

  def already_answered_result
    who = @team_question.answered_by.present? ? " por #{@team_question.answered_by}" : ''
    Result.new(status: :already_answered, message: "Esta pregunta ya fue respondida#{who}.")
  end

  def save_answer
    @team_question.update!(question: @question) if @question
    faq = @team_question.assistant.responses.create!(
      question: @team_question.question, answer: @answer, documentable: conversation
    )
    @team_question.update!(answer: @answer, answered_by: @answered_by, answered_at: Time.current,
                           status: :answered, assistant_response: faq)
  end

  def deliver
    if deliver_to_customer?
      send_customer_message
      @team_question.update!(delivery: :to_customer)
      '✅ Enviada al cliente y guardada como FAQ.'
    else
      post_note_for_agent
      @team_question.update!(delivery: :as_note)
      '✅ Guardada como FAQ. La conversación ya la atiende un asesor: se le dejó como nota.'
    end
  end

  def deliver_to_customer?
    conversation.pending? && conversation.can_reply?
  end

  def send_customer_message
    conversation.messages.create!(
      message_type: :outgoing, account_id: conversation.account_id, inbox_id: conversation.inbox_id,
      sender: @team_question.assistant, content: "Ya me confirmaron sobre lo que me preguntaste: #{@answer}"
    )
  end

  def post_note_for_agent
    by = @answered_by ? " (#{@answered_by})" : ''
    conversation.messages.create!(
      message_type: :outgoing, private: true, account_id: conversation.account_id, inbox_id: conversation.inbox_id,
      sender: @team_question.assistant,
      content: "✅ El equipo respondió en Cliq#{by}.\nPregunta: #{@team_question.question}\nRespuesta: #{@answer}"
    )
  end

  def conversation
    @team_question.conversation
  end
end
