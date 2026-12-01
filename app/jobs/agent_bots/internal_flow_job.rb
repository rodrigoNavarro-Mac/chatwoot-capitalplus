class AgentBots::InternalFlowJob < ApplicationJob
  queue_as :high

  def perform(agent_bot_id, payload)
    agent_bot = AgentBot.find_by(id: agent_bot_id)
    return unless agent_bot&.internal_flow?

    message = incoming_message(payload)
    return unless message
    return if captain_pilot_routed?(agent_bot, message)

    AgentBots::InternalFlowHandlerService.new(agent_bot, message.conversation, message).perform
  rescue StandardError => e
    Rails.logger.error("[AgentBots::InternalFlowJob] Error processing bot #{agent_bot_id}: #{e.message}")
    raise
  end

  private

  def incoming_message(payload)
    message = Message.find_by(id: payload[:id] || payload['id'])
    message if message&.incoming?
  end

  # Contactos en la lista piloto de la ficha del desarrollo: los atiende Captain en lugar del flujo.
  def captain_pilot_routed?(agent_bot, message)
    return false unless defined?(Captain::Developments::PilotRouter)

    Captain::Developments::PilotRouter.route(agent_bot, message)
  end
end
