# Ver CallAnalysis::HotLeadAlertService.
class CallAnalysis::HotLeadAlertJob < ApplicationJob
  queue_as :low

  def perform(call_analysis_id)
    analysis = CallAnalysis.find_by(id: call_analysis_id)
    CallAnalysis::HotLeadAlertService.new(analysis).perform if analysis
  end
end
