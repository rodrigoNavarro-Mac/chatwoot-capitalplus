class Captain::Developments::SyncJob < ApplicationJob
  queue_as :low
  discard_on ActiveJob::DeserializationError

  def perform(development)
    Captain::Developments::SyncService.new(development: development).perform
  end
end
