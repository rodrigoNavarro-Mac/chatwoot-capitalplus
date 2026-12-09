# Manda al cliente el material de ventas del desarrollo (brochure, master plan...) como archivo de WhatsApp.
# Solo los materiales que el equipo autorizó en la ficha; el archivo es el de la plantilla en el inbox.
class Captain::Tools::SendMaterialTool < Captain::Tools::BasePublicTool
  description 'Send the development sales material (brochure, master plan, technical sheet...) to the customer as a file. ' \
              'Use it when the customer asks for it, or offer it when it helps. Never paste links to these files and never ' \
              'promise material that is not in the list.'
  parameter :material, type: 'string', description: 'Exact name of the material to send'

  def description
    labels = Captain::Development.material_labels_for(@assistant)
    "#{super} Available materials: #{labels.join(' | ')}."
  end

  def perform(tool_context, material:)
    conversation = find_conversation(tool_context.state)
    return failure_result('Conversation not found', tool_context.state) unless conversation

    development = Captain::Development.for_conversation(conversation, assistant: @assistant)
    file = development&.material_for(material)
    return "Material \"#{material}\" is not available. Do not promise it; offer what you have." unless file

    result = Captain::Developments::SendMaterialService.new(conversation: conversation, material: file, sender: @assistant).perform
    log_tool_usage('send_material', conversation_id: conversation.id, material: file[:label], result: result)
    result_message(result, file[:label])
  end

  private

  def result_message(result, label)
    case result
    when :sent
      "#{label} sent to the customer. Do not repeat it or paste a link; just add a short message."
    when :window_closed
      'The WhatsApp 24h window is closed, the file could not be sent. Offer to have an advisor send it.'
    else
      "Could not send #{label}. Apologize briefly and offer to have an advisor send it."
    end
  end
end
