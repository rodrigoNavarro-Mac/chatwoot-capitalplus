# Publica en el canal del equipo en Zoho Cliq la pregunta que el agente no pudo responder.
#
# La URL (CAPTAIN_CLIQ_POST_URL) es la de la API de Cliq para escribir en un canal como bot, con
# su zapikey. El mensaje trae el botón "Responder", que invoca la función de botón del bot en Cliq
# (ver docs/captain-cliq-bot.md); esa función abre un formulario y su envío llama a
# Webhooks::CliqController con la referencia `Q-<token>` que va en el texto y en el botón.
class Captain::Cliq::PostQuestionService
  ANSWER_FUNCTION_NAME = 'responderduda'.freeze
  TIMEOUT_SECONDS = 10

  class PostError < StandardError; end

  def self.post_url
    InstallationConfig.find_by(name: 'CAPTAIN_CLIQ_POST_URL')&.value.presence
  end

  def self.configured?
    post_url.present? && InstallationConfig.find_by(name: 'CAPTAIN_CLIQ_INBOUND_SECRET')&.value.present?
  end

  def initialize(team_question)
    @team_question = team_question
    @conversation = team_question.conversation
  end

  def perform
    url = self.class.post_url
    raise PostError, 'CAPTAIN_CLIQ_POST_URL no está configurada' if url.blank?

    response = HTTParty.post(url, body: payload.to_json, headers: { 'Content-Type' => 'application/json' },
                                  timeout: TIMEOUT_SECONDS)
    raise PostError, "Cliq respondió #{response.code}: #{response.body.to_s.truncate(200)}" unless response.success?

    true
  end

  def payload
    {
      text: message_text,
      card: { title: "❓ Duda del agente — #{development_name}", theme: 'modern-inline' },
      buttons: [
        { label: 'Responder', type: '+', key: @team_question.reference,
          action: { type: 'invoke.function', data: { name: ANSWER_FUNCTION_NAME } } },
        { label: 'Ver conversación', type: '-', action: { type: 'open.url', data: { web: conversation_url } } }
      ]
    }
  end

  private

  # Primero lo que escribió el cliente, tal cual: es lo que el equipo debe contestar. El resumen del agente
  # es la pregunta con la que se guarda la FAQ, y se puede corregir en el formulario de Cliq.
  def message_text
    lines = []
    lines << "*El cliente escribió:* \"#{last_customer_message.truncate(300)}\"" if last_customer_message.present?
    lines << "*Resumen del agente:* #{@team_question.question}"
    lines << "*Cliente:* #{contact_label}"
    lines << "*Responder antes de:* #{expires_label} (después pasa a un asesor)"
    lines << 'Responde lo que preguntó el cliente: la respuesta se le envía tal cual y se guarda como FAQ. ' \
             'Si el resumen del agente no es fiel, corrígelo en el formulario.'
    lines << "Ref: #{@team_question.reference}"
    lines.join("\n")
  end

  def development_name
    @team_question.development&.name || @team_question.assistant.name
  end

  def last_customer_message
    @last_customer_message ||= @conversation.messages.incoming.where(private: false).reorder(:id).last&.content.to_s
  end

  def contact_label
    contact = @conversation.contact
    phone = contact&.phone_number.to_s.gsub(/\D/, '')
    masked = phone.present? ? "…#{phone.last(4)}" : 'sin teléfono'
    "#{contact&.name.presence || 'Sin nombre'} (#{masked})"
  end

  def expires_label
    @team_question.expires_at.in_time_zone('America/Mexico_City').strftime('%d/%m %H:%M')
  end

  def conversation_url
    "#{ENV.fetch('FRONTEND_URL', '')}/app/accounts/#{@conversation.account_id}/conversations/#{@conversation.display_id}"
  end
end
