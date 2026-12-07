require 'rails_helper'

describe CallAnalysis::ConversationGate do
  def seg(speaker, text, role_hint = nil)
    { 'speaker' => speaker, 'role_hint' => role_hint, 'text' => text }
  end

  def reason(*segments)
    described_class.new(segments: segments).reason
  end

  let(:agent_pitch) do
    'Hola Alex, habla Eunice Vázquez de Desarrollo Fuego, ya que había solicitado información sobre nuestros terrenos. ' \
      'Me pongo en contacto contigo para ver si podemos agendar una visita. Que tengas buen día.'
  end

  it 'lets a real two-sided conversation through' do
    expect(reason(seg('Agente', agent_pitch, 'agent'),
                  seg('Cliente', 'Sí, claro, me interesa mucho, ¿qué precios manejan ahorita?', 'external'),
                  seg('Agente', 'Desde 1.3 millones de pesos.', 'agent'))).to be_nil
  end

  it 'flags calls with almost no words as too_short' do
    expect(reason(seg('Agente', '¿Bueno? ¿Bueno?', 'agent'))).to eq('too_short')
  end

  it 'flags an operator voicemail greeting followed by the agent message' do
    expect(reason(seg('Cliente', 'La persona que usted llama no está disponible, deje su mensaje después del tono.', 'external'),
                  seg('Agente', agent_pitch, 'agent'))).to eq('voicemail')
  end

  it 'flags a voicemail greeting in an undiarized Whisper block' do
    expect(reason(seg('Transcripción', "Bienvenido al servicio de buzón de voz. #{agent_pitch}"))).to eq('voicemail')
  end

  it 'flags an agent-only message when diarization shows the contact never spoke' do
    expect(reason(seg('Agente', agent_pitch, 'agent'), seg('Cliente', 'Bueno.', 'external'))).to eq('one_sided')
  end

  it 'does not call an undiarized monologue one_sided (cannot know who spoke)' do
    expect(reason(seg('Transcripción', agent_pitch))).to be_nil
  end

  it 'flags the phone call-screening assistant when nobody picks up' do
    expect(reason(seg('Cliente', 'Hola, si dejas tu nombre y el motivo de tu llamada, revisaré si esta persona está disponible.', 'external'),
                  seg('Agente', agent_pitch, 'agent'))).to eq('voicemail')
  end

  it 'flags a voicemail even when diarization splits the machine voice into fragments' do
    expect(reason(seg('Cliente', 'Es el servicio de buzón de voz para nueve ocho tres', 'external'),
                  seg('Agente', 'Hola Alejandro, mi nombre es Eunice', 'agent'),
                  seg('Cliente', 'Por', 'external'),
                  seg('Agente', 'Vázquez de Fuego, te busco por tu solicitud de información.', 'agent'),
                  seg('Cliente', 'favor,', 'external'))).to eq('voicemail')
  end

  it 'flags the call-screening assistant saying the person is not available' do
    expect(reason(seg('Cliente', 'Hola, si dejas tu nombre y el motivo de tu llamada, revisaré si esta persona está disponible.', 'external'),
                  seg('Agente', 'Annelie Suarez de Terraquia', 'agent'),
                  seg('Cliente', 'Gracias, Suárez. Permanece en la línea. Esta persona no está disponible.', 'external')))
      .to eq('voicemail')
  end

  it 'lets the call through when a person answers after the call-screening assistant' do
    expect(reason(seg('Cliente', 'Hola, si deseas tu nombre y el motivo de tu llamada, revisaré si esta persona está disponible.', 'external'),
                  seg('Agente', 'Anely Suárez de Fuego Residencial.', 'agent'),
                  seg('Cliente', 'Ah, sí, ya ves que tengo cita contigo ahorita en la mañana, ¿me mandas la ubicación?', 'external'),
                  seg('Agente', 'Sí, justo te hablaba para confirmar nuestra cita de las 11.', 'agent'))).to be_nil
  end

  it 'does not flag a long real conversation that mentions a voicemail phrase' do
    turns = Array.new(6) do |i|
      if i.even?
        seg('Agente', "Te marqué ayer y me mandó a buzón de voz, por eso te busco hoy #{i}", 'agent')
      else
        seg('Cliente', "Sí, perdón, andaba ocupado en el trabajo #{i}", 'external')
      end
    end

    expect(reason(*turns)).to be_nil
  end
end
