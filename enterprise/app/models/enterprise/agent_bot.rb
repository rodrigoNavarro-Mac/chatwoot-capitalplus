module Enterprise::AgentBot
  def self.prepended(base)
    base.class_eval do
      has_one :captain_development, class_name: 'Captain::Development', dependent: :destroy
      after_update_commit :sync_captain_development, if: :captain_knowledge_changed?
    end
  end

  private

  # Las variables del bot son la base de conocimiento de su ficha de desarrollo: si cambian,
  # el agente de IA debe aprenderlas sin que nadie toque la ficha.
  def captain_knowledge_changed?
    return false unless saved_change_to_bot_config?

    before, after = saved_change_to_bot_config
    before.to_h['variables'] != after.to_h['variables']
  end

  def sync_captain_development
    captain_development&.enqueue_sync
  end
end
