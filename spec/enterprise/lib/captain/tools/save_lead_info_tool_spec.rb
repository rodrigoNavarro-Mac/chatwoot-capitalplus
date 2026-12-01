require 'rails_helper'

RSpec.describe Captain::Tools::SaveLeadInfoTool, type: :model do
  let(:account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:tool) { described_class.new(assistant) }
  let(:inbox) { create(:inbox, account: account) }
  let(:contact) { create(:contact, account: account, name: 'Sin nombre') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }
  let(:tool_context) { Struct.new(:state).new({ conversation: { id: conversation.id } }) }

  it 'exposes only optional parameters' do
    schema = tool.parameters_schema
    expect(schema.fetch('properties').keys).to contain_exactly('nombre', 'razon_compra', 'plazo', 'tipo_cita', 'horario_preferido')
    expect(Array(schema['required'])).to be_empty
  end

  it 'saves the same custom attribute keys as the flow bot, normalized to the Zoho pick list' do
    result = tool.perform(tool_context, nombre: 'Ana López', razon_compra: 'invertir', plazo: '1-3 MESES')

    attrs = conversation.reload.custom_attributes
    expect(attrs).to include('nombre' => 'Ana López', 'razon_compra' => 'Invertir', 'plazo' => '1-3 meses')
    expect(contact.reload.name).to eq('Ana López')
    expect(result).to include('Saved: nombre, razon_compra, plazo')
  end

  it 'ignores values outside the pick list' do
    tool.perform(tool_context, razon_compra: 'algo raro', plazo: 'Este mes')

    expect(conversation.reload.custom_attributes).not_to have_key('razon_compra')
    expect(conversation.custom_attributes['plazo']).to eq('Este mes')
  end

  it 'stores the preferred time under the key the flow bot used for the appointment type' do
    tool.perform(tool_context, tipo_cita: 'visita', horario_preferido: 'sábado a las 12')
    tool.perform(tool_context, tipo_cita: 'videollamada', horario_preferido: 'lunes 5pm')

    expect(conversation.reload.custom_attributes)
      .to include('tipo_cita' => 'videollamada', 'horario_visita' => 'sábado a las 12', 'horario_llamada' => 'lunes 5pm')
  end

  it 'posts the lead note once, when purchase reason and timeframe are both known' do
    expect { tool.perform(tool_context, razon_compra: 'Vivir') }.not_to(change { conversation.messages.where(private: true).count })
    expect { tool.perform(tool_context, plazo: 'Este mes') }.to change { conversation.messages.where(private: true).count }.by(1)
    expect { tool.perform(tool_context, nombre: 'Ana') }.not_to(change { conversation.messages.where(private: true).count })

    note = conversation.messages.where(private: true).last
    expect(note.content).to include('Razón de compra: Vivir', 'Plazo de decisión: Este mes')
    expect(note.sender).to eq(assistant)
  end

  it 'fails when there is nothing valid to save' do
    expect(tool.perform(tool_context, plazo: 'nunca')).to eq('No valid lead data to save')
  end
end
