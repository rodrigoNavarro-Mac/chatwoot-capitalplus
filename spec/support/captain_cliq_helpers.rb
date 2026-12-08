module CaptainCliqHelpers
  CLIQ_POST_URL = 'https://cliq.zoho.com/api/v2/channelsbyname/dudasbot/message?bot_unique_name=asesor&zapikey=abc'.freeze
  CLIQ_SECRET = 'secreto-de-prueba'.freeze

  def configure_captain_cliq!
    { 'CAPTAIN_CLIQ_POST_URL' => CLIQ_POST_URL, 'CAPTAIN_CLIQ_INBOUND_SECRET' => CLIQ_SECRET }.each do |name, value|
      config = InstallationConfig.find_or_initialize_by(name: name)
      config.value = value
      config.save!
    end
  end
end

RSpec.configure { |config| config.include CaptainCliqHelpers }
