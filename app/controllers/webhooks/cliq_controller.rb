# Recibe la respuesta del equipo a una pregunta del agente de IA. La llama el formulario
# "Responder" del bot de Zoho Cliq (docs/captain-cliq-bot.md) con:
#   header X-Chatwoot-Secret: <CAPTAIN_CLIQ_INBOUND_SECRET>
#   JSON { "reference": "Q-xxxxxxxxxx", "answer": "...", "answered_by": "Nombre", "question": "(opcional) pregunta corregida" }
# Responde { message } con un texto corto que la función de Cliq le muestra a quien respondió.
class Webhooks::CliqController < ActionController::API
  before_action :verify_secret!

  def team_answer
    team_question = find_team_question
    return render json: { message: '❌ No encontré esa pregunta. Revisa la referencia Q-.' }, status: :not_found unless team_question

    unless defined?(Captain::TeamQuestions::AnswerService)
      return render json: { message: '❌ Captain no está disponible.' }, status: :service_unavailable
    end

    result = Captain::TeamQuestions::AnswerService.new(team_question, answer: params[:answer], answered_by: params[:answered_by],
                                                                      question: params[:question]).perform
    render json: { message: result.message }, status: response_status(result)
  end

  private

  def find_team_question
    return unless defined?(Captain::TeamQuestion)

    token = params[:reference].to_s.strip.delete_prefix('Q-').delete_prefix('q-')
    return if token.blank?

    Captain::TeamQuestion.find_by(token: token)
  end

  def response_status(result)
    { ok: :ok, already_answered: :conflict }.fetch(result.status, :unprocessable_entity)
  end

  def verify_secret!
    expected = InstallationConfig.find_by(name: 'CAPTAIN_CLIQ_INBOUND_SECRET')&.value.to_s
    provided = request.headers['X-Chatwoot-Secret'].to_s
    return if expected.present? && ActiveSupport::SecurityUtils.secure_compare(expected, provided)

    render json: { message: '❌ No autorizado.' }, status: :unauthorized
  end
end
