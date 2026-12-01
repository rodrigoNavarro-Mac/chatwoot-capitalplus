json.payload do
  json.array! @agent_bots do |agent_bot|
    json.id agent_bot.id
    json.name agent_bot.name
    json.desarrollo agent_bot.bot_config.to_h.dig('variables', 'desarrollo')
    json.inbox_ids agent_bot.agent_bot_inboxes.map(&:inbox_id)
  end
end
