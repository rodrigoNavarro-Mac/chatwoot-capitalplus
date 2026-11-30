module Enterprise::Campaign
  extend ActiveSupport::Concern

  included do
    has_many :campaign_recipients, dependent: :delete_all
    before_update :initialize_whatsapp_cursor, if: :starting_whatsapp_campaign?
  end

  private

  # Fork: desactivado. Upstream inicializa whatsapp_cursor para que Campaigns::RecoverWhatsappCampaignsJob
  # reanude campanas atoradas via OneoffCampaignService#perform_batch. Nuestro servicio programa un job
  # por contacto (con pacing, ventana horaria, A/B y deduplicacion propia) y no implementa perform_batch,
  # asi que el rescate no debe tomar nuestras campanas: sin cursor, el job las ignora.
  def starting_whatsapp_campaign?
    false
  end

  def initialize_whatsapp_cursor
    # Commit recovery eligibility in the same update as the transition to Processing.
    self.whatsapp_cursor ||= 0
  end
end
