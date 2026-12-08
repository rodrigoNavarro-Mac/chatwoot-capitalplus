# Cuando el agente no encuentra la respuesta en su conocimiento, pregunta al equipo en Zoho Cliq en
# lugar de pasar la conversación a un asesor. El cliente sigue platicando con el agente mientras
# tanto; cuando el equipo responde, la respuesta le llega al cliente y queda como FAQ
# (Captain::TeamQuestions::AnswerService). Si vence el tiempo, pasa a un asesor (TimeoutJob).
class Captain::Tools::AskTeamTool < Captain::Tools::BasePublicTool
  description 'Ask the sales team (in Zoho Cliq) a question the customer asked that is NOT answered by faq_lookup. ' \
              'Use it instead of handoff when you lack the information. The question must be FAITHFUL to what the ' \
              'customer asked: keep their exact key words and meaning (e.g. "efectivo" stays "efectivo", never ' \
              '"contado"), do not add details, assumptions or interpretations they did not say, and do not include ' \
              'their name or personal data. Only add the development or lot if it helps context. ' \
              'Example: customer "Aceptan pago con 100% efectivo?" -> "¿Aceptan pago 100% en efectivo?". ' \
              'Never invent the answer.'
  parameter :question, type: 'string', required: true,
                       description: "The customer's question in Spanish, faithful to their own words and meaning"

  def perform(tool_context, question:)
    conversation = find_conversation(tool_context.state)
    return failure_result('Conversation not found', tool_context.state) unless conversation
    return failure_result('Conversation is not handled by the assistant', tool_context.state) unless conversation.pending?

    development = Captain::Development.for_conversation(conversation, assistant: @assistant)
    return unavailable_result unless development&.team_questions_available?

    pending_result(conversation, question) || ask(conversation, development, question.to_s.strip)
  end

  private

  # Evita repetir la misma pregunta mientras espera respuesta y limita cuántas quedan abiertas.
  def pending_result(conversation, question)
    pending = Captain::TeamQuestion.open_for(conversation).to_a
    normalized = Captain::TeamQuestion.normalize_question(question)
    duplicate = pending.find { |team_question| Captain::TeamQuestion.normalize_question(team_question.question) == normalized }
    return waiting_result(duplicate) if duplicate

    too_many_result if pending.size >= Captain::TeamQuestion::MAX_PENDING_PER_CONVERSATION
  end

  def ask(conversation, development, question)
    team_question = Captain::TeamQuestion.create!(
      assistant: @assistant, conversation: conversation, development: development, question: question,
      expires_at: development.team_question_timeout_minutes.minutes.from_now
    )
    Captain::Cliq::PostQuestionService.new(team_question).perform
    post_note(conversation, team_question)
    Captain::TeamQuestions::TimeoutJob.set(wait_until: team_question.expires_at).perform_later(team_question)
    log_tool_usage('asked_team', conversation_id: conversation.id, team_question_id: team_question.id)
    asked_result
  rescue Captain::Cliq::PostQuestionService::PostError, Net::OpenTimeout, Net::ReadTimeout, SocketError => e
    team_question&.update!(status: :failed, last_error: e.message.truncate(250))
    ChatwootExceptionTracker.new(e, account: conversation.account).capture_exception
    unavailable_result
  end

  def post_note(conversation, team_question)
    conversation.messages.create!(
      message_type: :outgoing, private: true, account_id: conversation.account_id, inbox_id: conversation.inbox_id,
      sender: @assistant, content: "🤖 Pregunté al equipo en Cliq: \"#{team_question.question}\""
    )
  end

  def asked_result
    'The question was sent to the team. Tell the customer briefly something like: "Déjame confirmarlo con el área ' \
      'correspondiente y te escribo en cuanto tenga la respuesta. Mientras, ¿tienes otra duda o te gustaría agendar ' \
      'una visita o una llamada?". Do NOT start with "Sí", "Claro" or anything that sounds like a yes or no to their ' \
      'question, do not anticipate or invent the answer, and do not hand off; the answer will be sent to the ' \
      'customer automatically when the team replies.'
  end

  def waiting_result(team_question)
    "You already asked the team: \"#{team_question.question}\" and they have not replied yet. Tell the customer you are " \
      'still waiting for the answer and offer to help with something else or to schedule a visit or call. Do not hand off.'
  end

  def too_many_result
    'There are already several questions waiting for the team in this conversation. Offer the customer to talk ' \
      'with an advisor (use handoff if they accept).'
  end

  def unavailable_result
    'The team cannot be asked right now. Be honest that you do not have that information and offer to connect ' \
      'the customer with an advisor (use handoff if they accept).'
  end
end
