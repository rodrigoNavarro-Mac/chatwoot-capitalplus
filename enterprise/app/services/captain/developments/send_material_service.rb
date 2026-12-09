# Manda un material de la ficha (ver Concerns::CaptainDevelopmentMaterials) como mensaje normal con archivo,
# dentro de la ventana de 24 h de WhatsApp: sin costo de plantilla y sin su texto de seguimiento.
class Captain::Developments::SendMaterialService
  MAX_FILE_SIZE = 50.megabytes

  def initialize(conversation:, material:, sender:)
    @conversation = conversation
    @material = material
    @sender = sender
  end

  # :sent, :window_closed o :failed
  def perform
    return :window_closed unless @conversation.can_reply?

    file = Down.download(@material[:media_url], max_size: MAX_FILE_SIZE)
    build_message(file).save!
    :sent
  rescue Down::Error, ActiveRecord::RecordInvalid => e
    Rails.logger.error("[Captain][SendMaterial] conversation=#{@conversation.id} material=#{@material[:label]} #{e.class}: #{e.message}")
    :failed
  end

  private

  def build_message(file)
    message = @conversation.messages.new(
      message_type: :outgoing, account_id: @conversation.account_id, inbox_id: @conversation.inbox_id, sender: @sender
    )
    attachment = message.attachments.new(account_id: @conversation.account_id, file_type: file_type(file.content_type))
    attachment.file.attach(io: file, filename: filename(file), content_type: file.content_type)
    message
  end

  def file_type(content_type)
    return :image if content_type.to_s.start_with?('image/')
    return :video if content_type.to_s.start_with?('video/')

    :file
  end

  # WhatsApp muestra el nombre del documento: el que se le puso en el inbox, con la extensión del archivo.
  def filename(file)
    original = file.original_filename.presence || File.basename(URI.parse(@material[:media_url]).path)
    name = @material[:media_name].to_s.strip.presence || @material[:label]
    extension = File.extname(original)
    name.end_with?(extension) ? name : "#{name}#{extension}"
  end
end
