# Tareas para pasar los inboxes de venta de los bots de flujos a Captain (agente de IA).
#
#   rake 'captain:developments:bootstrap[2]'   # crea una ficha por cada bot de flujos de venta
#   rake 'captain:switch_inbox[3,7]'            # inbox 3 deja el flujo y lo atiende el asistente 7
#   rake 'captain:rollback_inbox[3]'            # regresa el inbox 3 a su bot de flujos
module CaptainDevelopmentsTasks
  module_function

  def bootstrap(account)
    account.agent_bots.internal_flow.order(:id).each do |agent_bot|
      next puts("· Bot ##{agent_bot.id} #{agent_bot.name}: sin variable 'desarrollo', se omite") if desarrollo(agent_bot).blank?

      development = account.captain_developments.find_or_initialize_by(agent_bot: agent_bot)
      development.assistant_id ||= CaptainInbox.where(inbox_id: agent_bot.agent_bot_inboxes.select(:inbox_id)).pick(:captain_assistant_id)
      development.save!
      development.enqueue_sync unless development.previously_new_record?

      puts "✓ Bot ##{agent_bot.id} #{agent_bot.name} → ficha ##{development.id} (#{development.name}), " \
           "asistente: #{development.assistant_id || 'sin asignar'}"
    end
  end

  # Para soltar o regresar todos los inboxes de una ficha, usa el botón en Captain → Desarrollos
  # (Captain::Developments::GoLiveService). Estas tareas quedan para cambiar un inbox suelto.
  def switch_inbox(inbox, assistant)
    ActiveRecord::Base.transaction do
      # Inactivo y no borrado: Inbox#development_key sigue leyendo el desarrollo del bot.
      inbox.agent_bot_inbox&.update!(status: :inactive)
      CaptainInbox.find_or_create_by!(inbox: inbox) { |captain_inbox| captain_inbox.captain_assistant = assistant }
    end

    development = inbox.agent_bot&.captain_development
    if development
      development.update!(assistant: assistant) if development.assistant_id != assistant.id
      development.enqueue_sync
    end

    puts "✓ Inbox ##{inbox.id} #{inbox.name} ahora lo atiende '#{assistant.name}'. " \
         "development_key=#{inbox.reload.development_key.inspect}, ficha=#{development&.id || 'sin ficha'}"
  end

  def rollback_inbox(inbox)
    ActiveRecord::Base.transaction do
      CaptainInbox.where(inbox: inbox).destroy_all
      inbox.agent_bot_inbox&.update!(status: :active)
    end

    puts "✓ Inbox ##{inbox.id} #{inbox.name} regresó al bot de flujos (#{inbox.agent_bot&.name || 'sin bot'})"
  end

  def desarrollo(agent_bot)
    agent_bot.bot_config.to_h.dig('variables', 'desarrollo')
  end
end

namespace :captain do
  namespace :developments do
    desc 'Crea (idempotente) una ficha Captain::Development por cada bot de flujos de venta de la cuenta'
    task :bootstrap, [:account_id] => :environment do |_task, args|
      CaptainDevelopmentsTasks.bootstrap(Account.find(args.fetch(:account_id)))
    end
  end

  desc 'Cambia un inbox del bot de flujos a un asistente de Captain (el bot queda inactivo, no se borra)'
  task :switch_inbox, [:inbox_id, :assistant_id] => :environment do |_task, args|
    inbox = Inbox.find(args.fetch(:inbox_id))
    CaptainDevelopmentsTasks.switch_inbox(inbox, inbox.account.captain_assistants.find(args.fetch(:assistant_id)))
  end

  desc 'Regresa un inbox de Captain a su bot de flujos'
  task :rollback_inbox, [:inbox_id] => :environment do |_task, args|
    CaptainDevelopmentsTasks.rollback_inbox(Inbox.find(args.fetch(:inbox_id)))
  end
end
