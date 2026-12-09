# Suelta un desarrollo a todos sus clientes (o lo regresa al bot de flujos) desde Captain → Desarrollos.
#
# Soltar: en cada inbox de la ficha el AgentBotInbox queda inactivo (no se borra) y se crea el CaptainInbox con
# el asistente de la ficha. El desarrollo del inbox (Zoho, plantillas, reportes) lo sigue diciendo la ficha
# (Inbox#development_key). Regresar: se borra el CaptainInbox y el bot vuelve a activo (se religa si se quitó).
class Captain::Developments::GoLiveService
  class Error < StandardError; end

  def initialize(development)
    @development = development
  end

  # El inbox de la ficha y los que todavía tenga ligados su bot de flujos.
  def inboxes
    @inboxes ||= begin
      bot_inboxes = @development.agent_bot ? @development.agent_bot.agent_bot_inboxes.includes(:inbox).filter_map(&:inbox) : []
      [@development.inbox, *bot_inboxes].compact.uniq
    end
  end

  # En producción: todos los inboxes de la ficha los atiende su asistente.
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
    raise Error, 'La ficha no tiene inbox.' if inboxes.empty?
    raise Error, 'La ficha no tiene bot de flujos al cual regresar.' if @development.agent_bot.blank?

    ActiveRecord::Base.transaction do
      CaptainInbox.where(inbox_id: inboxes.map(&:id)).destroy_all
      inboxes.each do |inbox|
        bot_inbox = inbox.agent_bot_inbox || inbox.build_agent_bot_inbox(agent_bot: @development.agent_bot)
        bot_inbox.update!(status: :active)
      end
    end
  end

  private

  def validate_go_live!
    raise Error, 'Asigna un asistente a la ficha antes de soltarla.' if @development.assistant.blank?
    raise Error, 'Activa la ficha antes de soltarla.' unless @development.active?
    raise Error, 'Elige el inbox de la ficha antes de soltarla.' if inboxes.empty?
  end
end
