# Suelta un desarrollo a todos sus clientes (o lo regresa al bot de flujos) desde Captain → Desarrollos.
#
# Soltar: en cada inbox del bot de flujos de la ficha, el AgentBotInbox queda inactivo (no se borra, para que
# Inbox#development_key, Zoho y Revenue Intelligence sigan leyendo el desarrollo del bot) y se crea el
# CaptainInbox con el asistente de la ficha. Regresar: se borra el CaptainInbox y el bot vuelve a activo.
class Captain::Developments::GoLiveService
  class Error < StandardError; end

  def initialize(development)
    @development = development
  end

  def inboxes
    @inboxes ||= @development.agent_bot ? @development.agent_bot.agent_bot_inboxes.includes(:inbox).filter_map(&:inbox) : []
  end

  # En producción: todos los inboxes del bot los atiende el asistente de la ficha.
  def live?
    return false if inboxes.empty? || @development.assistant_id.blank?

    CaptainInbox.where(inbox_id: inboxes.map(&:id), captain_assistant_id: @development.assistant_id).count == inboxes.size
  end

  def go_live!
    validate_go_live!
    ActiveRecord::Base.transaction do
      inboxes.each do |inbox|
        inbox.agent_bot_inbox&.update!(status: :inactive)
        CaptainInbox.find_or_initialize_by(inbox: inbox).update!(captain_assistant: @development.assistant)
      end
    end
    @development.enqueue_sync
  end

  def rollback!
    raise Error, 'El bot de flujos de esta ficha no tiene inboxes.' if inboxes.empty?

    ActiveRecord::Base.transaction do
      CaptainInbox.where(inbox_id: inboxes.map(&:id)).destroy_all
      inboxes.each { |inbox| inbox.agent_bot_inbox&.update!(status: :active) }
    end
  end

  private

  def validate_go_live!
    raise Error, 'Asigna un asistente a la ficha antes de soltarla.' if @development.assistant.blank?
    raise Error, 'Activa la ficha antes de soltarla.' unless @development.active?
    raise Error, 'El bot de flujos de esta ficha no tiene inboxes.' if inboxes.empty?
  end
end
