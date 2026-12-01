# Guarda los datos de calificación del lead que antes capturaba el bot de flujos, con las mismas
# llaves en conversation.custom_attributes (las leen el push a Zoho, las cadencias y Revenue
# Intelligence). Los valores de razón de compra y plazo son los del pick list de Zoho.
class Captain::Tools::SaveLeadInfoTool < Captain::Tools::BasePublicTool
  RAZONES_COMPRA = ['Vivir', 'Invertir', 'Estoy explorando opciones'].freeze
  PLAZOS = ['Este mes', '1-3 meses', '3-6 meses', 'Más de 6 meses'].freeze
  TIPOS_CITA = %w[visita llamada videollamada].freeze

  description 'Save lead qualification data the customer shared in the conversation (name, purchase reason, ' \
              'purchase timeframe, preferred appointment type and time). Call it as soon as you learn any of these; ' \
              'send only the fields you know.'
  parameter :nombre, type: 'string', description: "Customer's full name, only if they told you", required: false
  parameter :razon_compra, type: 'string', required: false,
                           description: "Main purchase reason. One of: #{RAZONES_COMPRA.join(' | ')}"
  parameter :plazo, type: 'string', required: false,
                    description: "When they plan to buy. One of: #{PLAZOS.join(' | ')}"
  parameter :tipo_cita, type: 'string', required: false,
                        description: "Appointment type the customer wants. One of: #{TIPOS_CITA.join(' | ')}"
  parameter :horario_preferido, type: 'string', required: false,
                                description: "Customer's preferred day and time for the appointment, in their own words"

  def perform(tool_context, **lead_data)
    conversation = find_conversation(tool_context.state)
    return failure_result('Conversation not found', tool_context.state) unless conversation

    attributes = lead_attributes(**lead_data)
    return failure_result('No valid lead data to save', tool_context.state) if attributes.empty?

    had_qualification = qualified?(conversation.custom_attributes)
    capture = AgentBots::LeadCaptureService.new(conversation, sender: @assistant)
    saved = capture.capture(attributes)
    capture.post_lead_note if !had_qualification && qualified?(conversation.custom_attributes)

    log_tool_usage('saved_lead_info', conversation_id: conversation.id, fields: saved)
    "Saved: #{saved.join(', ')}. Do not tell the customer you saved anything; continue the conversation naturally."
  end

  private

  def lead_attributes(nombre: nil, razon_compra: nil, plazo: nil, tipo_cita: nil, horario_preferido: nil)
    attributes = {
      'nombre' => nombre.to_s.strip.presence,
      'razon_compra' => normalize(razon_compra, RAZONES_COMPRA),
      'plazo' => normalize(plazo, PLAZOS)
    }
    tipo = normalize(tipo_cita, TIPOS_CITA)
    if tipo.present?
      attributes['tipo_cita'] = tipo
      horario_key = tipo == 'visita' ? 'horario_visita' : 'horario_llamada'
      attributes[horario_key] = horario_preferido.to_s.strip.presence
    end
    attributes.compact
  end

  def normalize(value, allowed)
    return if value.blank?

    allowed.find { |option| option.casecmp?(value.to_s.strip) }
  end

  def qualified?(custom_attributes)
    custom_attributes['razon_compra'].present? && custom_attributes['plazo'].present?
  end
end
