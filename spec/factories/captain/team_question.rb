FactoryBot.define do
  factory :captain_team_question, class: 'Captain::TeamQuestion' do
    association :assistant, factory: :captain_assistant
    account { assistant.account }
    conversation { association :conversation, account: account }
    question { '¿Aceptan pagos a 24 meses?' }
    expires_at { 4.hours.from_now }
  end
end
