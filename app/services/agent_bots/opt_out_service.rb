# Baja de un lead: lo marca `Descartado` en Zoho, lo agrega a la lista de exclusión de campañas,
# le manda un mensaje de despedida y resuelve la conversación. Lo usan el bot de flujos (palabra
# "baja") y Captain (tool register_opt_out).
class AgentBots::OptOutService
  DEFAULT_FAREWELL = 'Has solicitado darte de baja. No te enviaremos más mensajes. ¡Hasta pronto!'.freeze

  def initialize(conversation, sender:, farewell: nil)
    @conversation = conversation
    @sender = sender
    @farewell = farewell.presence || DEFAULT_FAREWELL
  end

  def perform
    mark_as_descartado_in_zoho
    Campaigns::RecipientEligibility.opt_out!(@conversation.account_id, @conversation.contact.phone_number)
    send_farewell
    @conversation.resolved!
    Rails.logger.info("[OptOut] Conv ##{@conversation.id} — baja handled, marked Descartado in Zoho")
  end

  private

  def send_farewell
    @conversation.messages.create!(
      account_id: @conversation.account_id, inbox_id: @conversation.inbox_id,
      message_type: :outgoing, content: @farewell, sender: @sender
    )
  end

  def mark_as_descartado_in_zoho
    ext = @conversation.contact.additional_attributes&.dig('external')
    zoho_id = ext&.dig('zoho_id')
    zoho_hook = AgentBots::ZohoLeadLookupService.new(@conversation).zoho_hook
    return unless zoho_id.present? && zoho_hook.present?

    client = if ext&.dig('zoho_module') == 'Contacts'
               Crm::Zoho::Api::ContactsClient.new(zoho_hook)
             else
               Crm::Zoho::Api::LeadsClient.new(zoho_hook)
             end
    client.update(zoho_id, { 'Lead_Status' => 'Descartado' })
  rescue StandardError => e
    Rails.logger.error("[OptOut] Conv ##{@conversation.id} — failed to mark Descartado in Zoho: #{e.message}")
  end
end
