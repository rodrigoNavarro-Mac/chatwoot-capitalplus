# Resumen de coaching de un agente en un periodo: agrega en Ruby sus análisis de conversaciones
# reales (promedios por etapa, resultados, objeciones, captura de calificación) y le pide a un LLM
# convertirlo en 2-3 fortalezas y 2-3 mejoras accionables con frases de ejemplo — usando solo la
# evidencia citada por los análisis, sin inventar. Se cachea porque el reporte lo pide bajo demanda.
class CallAnalysis::AgentCoachingService < Llm::BaseAiService
  MIN_CONVERSATIONS = 3
  EVIDENCE_PER_STAGE = 5
  WEAK_STAGES = 2
  CACHE_TTL = 12.hours

  def initialize(account:, agent:, range:)
    super(fallback_model: ENV['CALL_ANALYSIS_LLM_MODEL'].presence)
    @account = account
    @agent = agent
    @range = range
  end

  # { agent_id:, conversations:, stats:, coaching: {...} } o { error: 'not_enough_calls' | 'model_error' }
  def perform
    return { agent_id: agent.id, conversations: analyses.size, error: 'not_enough_calls' } if analyses.size < MIN_CONVERSATIONS

    Rails.cache.fetch(cache_key, expires_in: CACHE_TTL) do
      { agent_id: agent.id, conversations: analyses.size, stats: stats, coaching: generate_coaching }
    end
  rescue RubyLLM::Error, JSON::ParserError => e
    ChatwootExceptionTracker.new(e, account: account).capture_exception
    { agent_id: agent.id, conversations: analyses.size, error: 'model_error' }
  end

  private

  attr_reader :account, :agent, :range

  def analyses
    @analyses ||= account.call_analyses.completed_scope.where(agent_id: agent.id, analyzed_at: range)
                         .where.not(confidence: 'low').to_a
  end

  def cache_key
    ['call_coaching', account.id, agent.id, range.begin.to_i, range.end.to_i, analyses.size, analyses.map(&:updated_at).max.to_i].join('/')
  end

  def stats
    @stats ||= outcome_stats.merge(behaviour_stats)
  end

  def outcome_stats
    {
      average_score: average(analyses.filter_map(&:total_score)),
      stage_averages: stage_averages,
      outcomes: analyses.map(&:outcome_type).tally,
      objections: all_objections.pluck('category').tally
    }
  end

  def behaviour_stats
    {
      objections_explored_rate: rate(all_objections) { |o| o['explored'] },
      qualification_capture_rate: qualification_capture_rate,
      cta_rate: rate(analyses) { |a| a.metrics.to_h['cta_used'] },
      average_talk_ratio: average(analyses.filter_map { |a| a.metrics.to_h['talk_ratio'] })
    }
  end

  def stage_averages
    analyses.flat_map { |a| a.scorecard.to_h['stage_scores'].to_h.to_a }
            .select { |(_stage, score)| score }
            .group_by(&:first)
            .transform_values { |pairs| average(pairs.map(&:last)) }
  end

  def qualification_capture_rate
    keys = analyses.flat_map { |a| a.qualification_map.to_h.to_a }
    keys.group_by(&:first).transform_values { |pairs| rate(pairs) { |(_key, value)| value.is_a?(Hash) && value['captured'] } }
  end

  def all_objections
    analyses.flat_map { |a| Array(a.objections) }
  end

  # Evidencia textual que el LLM de análisis ya citó para las etapas más débiles y más fuertes.
  def stage_evidence
    sorted = stats[:stage_averages].sort_by { |_stage, avg| avg }
    focus = (sorted.first(WEAK_STAGES) + sorted.last(1)).map(&:first).uniq
    focus.index_with { |stage| evidence_for(stage) }
  end

  def evidence_for(stage)
    entries = analyses.filter_map { |a| a.llm_raw_response.to_h.dig('scorecard_stages', stage) }
    entries.select { |entry| entry.is_a?(Hash) && entry['evidence'].present? }
           .sort_by { |entry| entry['score'].to_i }
           .first(EVIDENCE_PER_STAGE)
           .map { |entry| "#{entry['score']}: #{entry['evidence']}" }
  end

  def generate_coaching
    response = json_chat(temperature: 0.4).with_instructions(system_prompt).ask(user_prompt)
    JSON.parse(sanitize_json_response(response.content)).slice('summary', 'strengths', 'improvements', 'focus_next_week')
  end

  def system_prompt
    <<~PROMPT
      Eres coach de ventas telefónicas de una inmobiliaria. Recibes estadísticas agregadas de las
      llamadas reales de UN agente en un periodo y evidencia textual que un analista ya extrajo por
      etapa del scorecard. Escribe retroalimentación concreta, en español, en segunda persona
      ("tú"), tono directo y respetuoso.

      Reglas:
      - Básate SOLO en los datos y la evidencia recibidos. No inventes citas ni números.
      - Prioriza las etapas con promedio más bajo y lo que más afecta el resultado (agendar citas).
      - Cada mejora debe ser una acción observable en la próxima llamada, con una frase de ejemplo
        que el agente pueda decir tal cual.
      - Si hay pocas llamadas, dilo en el resumen y no generalices de más.

      Responde ÚNICAMENTE con JSON:
      {"summary": "2-3 oraciones",
       "strengths": [{"title": "...", "evidence": "..."}],
       "improvements": [{"title": "...", "why": "...", "how": "...", "example_phrase": "..."}],
       "focus_next_week": "una sola prioridad"}
      Máximo 3 fortalezas y 3 mejoras.
    PROMPT
  end

  def user_prompt
    <<~PROMPT
      Agente: #{agent.name} — rol principal: #{analyses.filter_map(&:role).tally.max_by(&:last)&.first || 'desconocido'}
      Conversaciones reales analizadas: #{analyses.size}
      Estadísticas: #{stats.to_json}
      Pesos del scorecard (importancia de cada etapa): #{CallAnalysis::ScorecardConfig::RAW.transform_values { |v| v['weights'] }.to_json}
      Evidencia por etapa (score: evidencia): #{stage_evidence.to_json}
    PROMPT
  end

  def average(values)
    values.empty? ? nil : (values.sum(&:to_f) / values.size).round(1)
  end

  def rate(list, &)
    list.empty? ? nil : (list.count(&) * 100.0 / list.size).round(1)
  end
end
