class Captain::Conversation::MessageHistoryBuilderService
  RESOLUTION_MARKER = '<conversation_boundary status="resolved" />'.freeze
  # additional_attributes de la conversación: id del primer mensaje que ve el agente (ver PilotRouter).
  HISTORY_START_KEY = 'captain_history_start_message_id'.freeze

  pattr_initialize [:conversation!]

  def perform
    conversation_messages_for_context.filter_map do |message|
      message_hash = message_hash_for_context(message)
      next if message_hash.blank?

      message_hash[:agent_name] = message.additional_attributes['agent_name'] if message.additional_attributes&.dig('agent_name').present?
      message_hash
    end
  end

  private

  def conversation_messages_for_context
    scope = conversation.messages
                        .where(private: false, message_type: [:incoming, :outgoing, :activity])
                        .not_forwarded
                        .reorder(created_at: :asc, id: :asc)
    start_id = conversation.additional_attributes.to_h[HISTORY_START_KEY]
    start_id.present? ? scope.where('messages.id >= ?', start_id.to_i) : scope
  end

  def message_hash_for_context(message)
    return activity_message_hash(message) if message.message_type == 'activity'

    content = prepare_multimodal_message_content(message)
    return if content.blank?

    {
      content: content,
      role: determine_role(message)
    }
  end

  def activity_message_hash(message)
    activity = message.content_attributes.to_h['activity'].to_h
    return unless activity['type'] == 'conversation_status_changed' && activity['status'] == 'resolved'

    {
      content: RESOLUTION_MARKER,
      role: 'assistant'
    }
  end

  def determine_role(message)
    message.message_type == 'incoming' ? 'user' : 'assistant'
  end

  def prepare_multimodal_message_content(message)
    if message.outgoing? && message.sender_type == 'Captain::Assistant' && !message.deleted
      message_attributes = message.additional_attributes.to_h
      response_parts_attribute = Captain::Assistant::ResponseParts::MESSAGE_ATTRIBUTE_KEY
      if message_attributes.key?(response_parts_attribute)
        return Captain::Assistant::ResponseParts.new(message_attributes[response_parts_attribute]).plain_text.presence
      end
    end

    content = Captain::OpenAiMessageBuilderService.new(message: message).generate_content
    message.incoming? ? content : without_images(content)
  end

  # Las imágenes que mandamos nosotros (bot de flujos, asesores, campañas) no se le pasan al modelo: no le
  # dicen nada del cliente, cuestan tokens en cada turno y, si su liga externa ya no existe (404), la
  # descarga tumba la respuesta completa y la conversación termina en handoff por falla. Se dejan como texto.
  def without_images(content)
    return content unless content.is_a?(Array)

    texts = content.select { |part| part[:type] == 'text' }.pluck(:text)
    texts << '[Se envió una imagen]' if content.any? { |part| part[:type] == 'image_url' }
    texts.join(' ').presence
  end
end
