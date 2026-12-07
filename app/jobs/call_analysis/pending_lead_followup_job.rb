# Cada hora: seguimiento de leads nuevos sin llamada en las cuentas con Zoho conectado
# (ver CallAnalysis::PendingLeadFollowupService).
class CallAnalysis::PendingLeadFollowupJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    Account.where(id: Integrations::Hook.where(app_id: 'zoho_crm', status: 'enabled').select(:account_id)).find_each do |account|
      CallAnalysis::PendingLeadFollowupService.new(account: account).perform
    end
  end
end
