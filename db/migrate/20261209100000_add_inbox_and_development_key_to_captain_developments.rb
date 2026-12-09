# La ficha del desarrollo pasa a decir a qué inbox de WhatsApp pertenece y con qué nombre lo conoce Zoho
# ("Desarrollo"), para no depender de que el bot de flujos siga ligado al inbox. Se llena con lo que hoy
# tiene el bot: su variable `desarrollo` y su inbox (o, si ya se quitó el bot, el inbox que atiende el
# asistente de la ficha).
class AddInboxAndDevelopmentKeyToCaptainDevelopments < ActiveRecord::Migration[7.1]
  def up
    add_reference :captain_developments, :inbox, foreign_key: { on_delete: :nullify }, index: { unique: true }
    add_column :captain_developments, :development_key, :string

    backfill
  end

  def down
    remove_column :captain_developments, :development_key
    remove_reference :captain_developments, :inbox
  end

  private

  def backfill
    select_rows('SELECT id, agent_bot_id, assistant_id FROM captain_developments ORDER BY id').each do |id, agent_bot_id, assistant_id|
      key = select_value("SELECT bot_config #>> '{variables,desarrollo}' FROM agent_bots WHERE id = #{agent_bot_id.to_i}")
      inbox_id = inbox_for(agent_bot_id, assistant_id)
      execute(<<~SQL.squish)
        UPDATE captain_developments
        SET development_key = #{quote(key.presence)}, inbox_id = #{inbox_id ? inbox_id.to_i : 'NULL'}
        WHERE id = #{id.to_i}
      SQL
    end
  end

  def inbox_for(agent_bot_id, assistant_id)
    from_bot = select_values("SELECT inbox_id FROM agent_bot_inboxes WHERE agent_bot_id = #{agent_bot_id.to_i} ORDER BY id")
    candidates = from_bot.presence || captain_inboxes_for(assistant_id)
    candidates.find { |inbox_id| select_value("SELECT 1 FROM captain_developments WHERE inbox_id = #{inbox_id.to_i}").nil? }
  end

  def captain_inboxes_for(assistant_id)
    return [] if assistant_id.blank?

    select_values("SELECT inbox_id FROM captain_inboxes WHERE captain_assistant_id = #{assistant_id.to_i} ORDER BY id")
  end

  def quote(value)
    connection.quote(value)
  end
end
