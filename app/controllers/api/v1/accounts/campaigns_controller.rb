class Api::V1::Accounts::CampaignsController < Api::V1::Accounts::BaseController
  RESULTS_PER_PAGE = 25

  before_action :campaign, except: [:index, :create, :csv_usage_report, :csv_preview, :segment_preview, :segment_contacts]
  before_action :check_authorization
  before_action :set_current_page, only: [:recipients]

  def index
    @campaigns = Current.account.campaigns
  end

  def show; end

  def metrics
    @metrics = Campaigns::CampaignMetricsBuilder.new(@campaign).build
  end

  def recipients
    scope = Campaigns::CampaignRecipientsFinder.new(@campaign, params).perform

    respond_to do |format|
      format.json do
        @recipients = scope.page(@current_page).per(RESULTS_PER_PAGE)
        @recipients_count = @recipients.total_count
      end
      format.csv do
        send_data generate_recipients_csv(scope), filename: recipients_csv_filename, type: 'text/csv; charset=utf-8'
      end
    end
  end

  def csv_usage_report
    @csv_usage_report = Campaigns::CsvUsageReportBuilder.new(Current.account).build
  end

  def csv_preview
    file = params[:csv_audience]
    return render json: { valid: false, errors: ['No se recibió ningún archivo'] } if file.blank?

    render json: Campaigns::CsvPreviewService.new(account: Current.account, file: file).build
  end

  # Audience preview for a saved contact segment, computed the same way the real send resolves it
  # include_ids / exclude_ids: the contacts added or removed by hand in the form, not saved yet
  def segment_preview
    audience = Campaigns::SegmentAudience.new(account: Current.account, segment_id: params[:custom_filter_id],
                                              include_ids: params[:include_ids], exclude_ids: params[:exclude_ids])
    return render json: { error: 'Segment not found' }, status: :not_found if audience.segment.nil?

    render json: audience.preview
  rescue CustomExceptions::Base => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # Paginated, searchable segment members, so the form can remove specific contacts from the audience
  def segment_contacts
    audience = Campaigns::SegmentAudience.new(account: Current.account, segment_id: params[:custom_filter_id])
    return render json: { error: 'Segment not found' }, status: :not_found if audience.segment.nil?

    members = audience.members(query: params[:q], page: params[:page] || 1)
    render json: {
      meta: { count: members.total_count, current_page: members.current_page },
      payload: members.map { |contact| contact.slice(:id, :name, :phone_number) }
    }
  rescue CustomExceptions::Base => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def create
    @campaign = Current.account.campaigns.create!(campaign_params)
  end

  def update
    @campaign.with_lock do
      if @campaign.one_off? && !@campaign.active?
        render json: { error: 'The campaign has already started' }, status: :unprocessable_entity
      else
        @campaign.update!(campaign_params)
      end
    end
  end

  def destroy
    @campaign.destroy!
    head :ok
  end

  def pause
    return render json: { error: 'Campaign is not running' }, status: :unprocessable_entity unless @campaign.pause!

    Campaigns::CancelScheduledJobsJob.perform_later(@campaign.id)
  end

  def resume
    return render json: { error: 'Campaign is not paused' }, status: :unprocessable_entity unless @campaign.resume!

    Campaigns::ResumeCampaignJob.perform_later(@campaign.id)
  end

  private

  def campaign
    @campaign ||= Current.account.campaigns.find_by!(display_id: params[:id])
  end

  def set_current_page
    @current_page = params[:page] || 1
  end

  def generate_recipients_csv(scope)
    csv = CSV.generate do |rows|
      rows << ['Teléfono', 'Nombre', 'Plantilla', 'Estado', 'Enviado', 'Entregado', 'Leído', 'Motivo de falla', 'Respondió']
      scope.find_each(batch_size: 1000) do |delivery|
        rows << [
          delivery.phone_number,
          delivery.contact&.name || delivery.contact_name || delivery.phone_number,
          delivery.template_variant,
          delivery.status,
          delivery.sent_at,
          delivery.delivered_at,
          delivery.read_at,
          delivery.failed_reason,
          delivery.responded_at.present?
        ]
      end
    end

    "\xEF\xBB\xBF#{csv}"
  end

  def recipients_csv_filename
    "#{@campaign.title.parameterize}-destinatarios-#{Date.current.iso8601}.csv"
  end

  def campaign_params
    permitted = permitted_campaign_params
    # permit drops an explicit null, which is how the form turns an A/B test off on edit
    permitted[:template_variant_b] = nil if params[:campaign].key?(:template_variant_b) && params[:campaign][:template_variant_b].nil?
    permitted
  end

  def permitted_campaign_params
    params.require(:campaign).permit(:title, :description, :message, :enabled, :trigger_only_during_business_hours, :inbox_id, :sender_id,
                                     :scheduled_at, :delay_min_seconds, :delay_max_seconds, :send_window_start, :send_window_end, :timezone,
                                     :audience_type, :csv_audience, :ab_split,
                                     audience: [:type, :id], trigger_rules: {}, template_params: {},
                                     template_variant_b: [:message, { template_params: {} }])
  end
end
