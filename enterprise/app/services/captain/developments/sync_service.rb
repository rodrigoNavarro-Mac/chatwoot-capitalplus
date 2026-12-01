# Mantiene el Captain::Document de una ficha de desarrollo igual a su markdown.
#
# - Sin documento: lo crea como documento markdown (queda `available`, sin crawl ni auto-sync).
# - Contenido distinto: actualiza `content`, lo que dispara Captain::Documents::ResponseBuilderJob y
#   regenera las FAQs no editadas a mano.
# - Inactivo / sin asistente: destruye el documento (y con él sus FAQs).
# Nunca relanza: un error queda en `sync_status: failed` + `last_sync_error` para mostrarlo en la UI.
class Captain::Developments::SyncService
  pattr_initialize [:development!]

  # Bloquea la fila de la ficha: dos syncs simultáneos (crear la ficha y asignarle asistente encolan
  # uno cada uno) creaban dos documentos duplicados. with_lock también relee el registro.
  def perform
    development.with_lock do
      next remove_document if !development.active? || development.assistant.blank?

      upsert_document(development.to_knowledge_markdown)
      mark_synced
    end
  rescue StandardError => e
    mark_failed(e)
  end

  private

  def upsert_document(markdown)
    document = current_document
    if document.nil?
      create_document(markdown)
    elsif document.content != markdown
      update_document(document, markdown)
    end
  end

  def mark_failed(error)
    Rails.logger.error("[Captain::Developments::SyncService] development=#{development.id} error=#{error.class}: #{error.message}")
    development.update_columns(sync_status: :failed, last_sync_error: error.message.truncate(500), updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  # El documento solo sirve si pertenece al asistente actual; si se cambió de asistente, se borra.
  def current_document
    document = development.document
    return if document.nil?
    return document if document.assistant_id == development.assistant_id

    document.destroy!
    nil
  end

  def create_document(markdown)
    document = development.assistant.documents.create!(name: document_name, markdown_content: markdown)
    development.update_columns(document_id: document.id) # rubocop:disable Rails/SkipsModelValidations
  end

  def update_document(document, markdown)
    document.markdown_file.attach(io: StringIO.new(markdown), filename: "#{document_name}.md", content_type: 'text/markdown', identify: false)
    document.update!(content: markdown, name: "#{document_name}.md")
  end

  def remove_document
    development.document&.destroy!
    development.update_columns(document_id: nil) # rubocop:disable Rails/SkipsModelValidations
    mark_synced
  end

  def mark_synced
    development.update_columns(sync_status: :synced, last_synced_at: Time.current, last_sync_error: nil, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  def document_name
    "Desarrollo #{development.name}".parameterize(separator: '_')
  end
end
