class AgentBots::ReactivationJob < ApplicationJob
  queue_as :scheduled_jobs

  # Rango en horas desde el último mensaje del bot en que se dispara la reactivación.
  # Con ventana de 24h de Meta, buscamos conversaciones entre 20 y 23h sin respuesta.
  REACTIVATION_WINDOW = (20.hours.ago..23.hours.ago).freeze

  def perform
    reactivate_flow_conversations
    reactivate_captain_conversations
  end

  private

  def reactivate_flow_conversations
    bot_map = active_internal_flow_bots
    return if bot_map.empty?

    stale_conversations(bot_map.keys).each do |conversation|
      agent_bot = bot_map[conversation.inbox_id]
      next unless reactivation_enabled?(agent_bot)
      next unless bot_is_waiting?(conversation)
      next if already_reactivated?(conversation)

      send_reactivation(conversation, agent_bot)
    rescue StandardError => e
      Rails.logger.error(
        "[AgentBots::ReactivationJob] conversation=#{conversation.id} error=#{e.message}"
      )
    end
  end

  # Inboxes que pasaron del bot de flujos a Captain: el mensaje de reactivación sigue saliendo de la
  # config del bot (ligado por su ficha de desarrollo), firmado por el asistente.
  def reactivate_captain_conversations
    captain_development_bots.each do |inbox_id, (assistant, agent_bot)|
      next unless reactivation_enabled?(agent_bot)

      Conversation.pending.where(inbox_id: inbox_id, assignee_id: nil)
                  .where(last_activity_at: 23.hours.ago..20.hours.ago).find_each do |conversation|
        next unless captain_is_waiting?(conversation)
        next if already_reactivated?(conversation)

        send_reactivation(conversation, agent_bot, sender: assistant)
      rescue StandardError => e
        Rails.logger.error("[AgentBots::ReactivationJob] captain conversation=#{conversation.id} error=#{e.message}")
      end
    end
  end

  # { inbox_id => [assistant, agent_bot] } de los inboxes atendidos por un asistente con ficha de desarrollo.
  def captain_development_bots
    return {} unless defined?(Captain::Development)

    Captain::Development.where(active: true).where.not(assistant_id: nil).includes(:agent_bot, :assistant)
                        .each_with_object({}) do |development, map|
      CaptainInbox.where(captain_assistant_id: development.assistant_id).pluck(:inbox_id).each do |inbox_id|
        map[inbox_id] = [development.assistant, development.agent_bot]
      end
    end
  end

  def captain_is_waiting?(conversation)
    last_message = conversation.messages.where(private: false).where.not(message_type: :activity).order(:created_at).last
    last_message&.outgoing? && last_message.sender_type == 'Captain::Assistant'
  end

  # Devuelve { inbox_id => agent_bot } para todos los inboxes con bot internal_flow activo.
  def active_internal_flow_bots
    AgentBotInbox.active
                 .joins(:agent_bot)
                 .where(agent_bots: { bot_type: 'internal_flow' })
                 .each_with_object({}) do |abi, hash|
                   hash[abi.inbox_id] = abi.agent_bot
                 end
  end

  # Conversaciones abiertas, sin agente asignado, cuya última actividad
  # cayó en la ventana de reactivación (20-23h atrás).
  def stale_conversations(inbox_ids)
    Conversation.open
                .where(inbox_id: inbox_ids)
                .where(assignee_id: nil)
                .where(last_activity_at: 23.hours.ago..20.hours.ago)
  end

  # El último mensaje debe ser saliente del bot y el paso actual debe estar activo.
  def bot_is_waiting?(conversation)
    last_outgoing = conversation.messages
                                .where(message_type: :outgoing)
                                .order(:created_at)
                                .last
    return false unless last_outgoing&.sender_type == 'AgentBot'

    conversation.custom_attributes['_bot_current_step'].present?
  end

  def reactivation_enabled?(agent_bot)
    config = agent_bot.bot_config.with_indifferent_access
    config.dig(:reactivation, :enabled) == true
  end

  # Evita mandar el mensaje más de una vez si el job corre varias veces
  # dentro de la misma ventana de 3h.
  def already_reactivated?(conversation)
    conversation.custom_attributes['_bot_reactivated_at'].present?
  end

  def send_reactivation(conversation, agent_bot, sender: agent_bot)
    config  = agent_bot.bot_config.with_indifferent_access
    message = config.dig(:reactivation, :message).to_s.strip
    return if message.blank?

    content = AgentBots::MessageInterpolator.call(message, config: config, conversation: conversation)
    if sender.is_a?(AgentBot)
      params = { content: content, private: false, message_type: 'outgoing', sender_type: 'AgentBot', sender_id: sender.id }
      Messages::MessageBuilder.new(nil, conversation, params).perform
    else
      conversation.messages.create!(account_id: conversation.account_id, inbox_id: conversation.inbox_id,
                                    message_type: :outgoing, content: content, sender: sender)
    end

    # Marca para no reactivar dos veces en la misma ventana
    updated_attrs = conversation.custom_attributes.merge(
      '_bot_reactivated_at' => Time.current.iso8601
    )
    conversation.update!(custom_attributes: updated_attrs)

    Rails.logger.info(
      "[AgentBots::ReactivationJob] Reactivation sent conversation=#{conversation.id} bot=#{agent_bot.id}"
    )
  end
end
