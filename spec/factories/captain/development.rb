FactoryBot.define do
  factory :captain_development, class: 'Captain::Development' do
    association :account
    agent_bot do
      association :agent_bot, :internal_flow, account: account,
                                              bot_config: { 'variables' => { 'desarrollo' => 'Fuego', 'precio_desde' => '$1,372,750 MXN' } }
    end
  end
end
