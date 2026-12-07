# Extracción estructurada por LLM de una llamada de Aircall ya transcrita — mismo patrón que
# Reports::WeeklyOpsAnalysisLlmService (response_format json_object, sanitize_json_response
# heredado de Llm::BaseAiService, ChatwootExceptionTracker en error).
#
# El LLM NUNCA calcula el score total ponderado ni decide metrics de talk ratio/preguntas — eso ya
# viene calculado en Ruby (ver Voice::ConversationMetricsCalculator, CallAnalysis::AnalyzeJob) y
# se le pasa como "verdad objetiva" en el prompt. El LLM solo clasifica, extrae y da sub-scores
# cualitativos por etapa del scorecard — el total lo calcula CallAnalysis::ScorecardCalculator,
# para poder re-ponderar sin volver a llamar al modelo.
class CallAnalysis::StructuredAnalysisLlmService < Llm::BaseAiService
  PROMPT_VERSION = 'v3'.freeze
  # Clasificación/extracción, no redacción: temperatura baja para que la misma llamada dé el mismo
  # resultado (Llm::Models.temperature_for la descarta en modelos que no la aceptan).
  ANALYSIS_TEMPERATURE = 0.2

  QUALIFICATION_KEYS = %w[
    intencion_vivir_invertir necesidad_concreta requisito_indispensable presupuesto
    forma_pago_credito momento_compra tomadores_decision alternativas_competencia
    bloqueo_principal siguiente_paso
  ].freeze

  OBJECTION_CATEGORIES = %w[
    financiera producto ubicacion entrega_preventa confianza necesidad_alternativa
    timing autoridad expectativa_fallida
  ].freeze

  RISK_TYPES = %w[
    improvisar_condiciones mensualidades_sin_contexto desconocer_requisitos
    incompatibilidad_tardia afirmaciones_absolutas compartir_condiciones_terceros
    desacreditar_competencia urgencia_antes_de_valor
  ].freeze

  EXPECTED_KEYS = %w[
    role role_confidence_note conversation_type confidence confidence_reason intent_level
    intent_signals outcome_type outcome_at outcome_evidence qualification_map objections
    contactability risks presentation_quality scorecard_stages questions_llm_adjusted
  ].freeze

  # CALL_ANALYSIS_LLM_MODEL permite subir a un modelo más capaz solo para este análisis (ej.
  # gpt-6-sol) sin cambiar el modelo de Captain de toda la instalación.
  def initialize(account:, call:, project_name:, role_hint:, metrics:, fixed_role: nil)
    super(fallback_model: ENV['CALL_ANALYSIS_LLM_MODEL'].presence)
    @account = account
    @call = call
    @project_name = project_name
    @role_hint = role_hint
    @fixed_role = fixed_role.presence_in(CallAnalysis::ROLES)
    @metrics = metrics
  end

  # { error: 'model_error' | 'invalid_format' } en fallo, o el hash de campos EXPECTED_KEYS en éxito.
  def generate
    # RubyLLM 2 quito with_params: json_chat (Llm::BaseAiService) pone el modo JSON segun el protocolo
    response = json_chat(temperature: ANALYSIS_TEMPERATURE)
               .with_instructions(system_prompt)
               .ask(user_prompt)
    parse_response(response.content)
  rescue RubyLLM::Error => e
    ChatwootExceptionTracker.new(e, account: account).capture_exception
    { error: 'model_error' }
  end

  private

  attr_reader :account, :call, :project_name, :role_hint, :metrics, :fixed_role

  def parse_response(content)
    parsed = JSON.parse(sanitize_json_response(content))
    fill_missing_role!(parsed)
    force_fixed_role!(parsed)
    validate!(parsed)
    parsed.slice(*EXPECTED_KEYS).merge('objections' => sanitize_objections(parsed['objections']), 'risks' => sanitize_risks(parsed['risks']))
  rescue JSON::ParserError => e
    Rails.logger.error("[CallAnalysis::StructuredAnalysisLlmService] error parseando respuesta: #{e.message}")
    { error: 'invalid_format' }
  rescue InvalidClassificationError => e
    Rails.logger.error("[CallAnalysis::StructuredAnalysisLlmService] respuesta incompleta: #{e.message}")
    { error: 'invalid_format' }
  end

  class InvalidClassificationError < StandardError; end

  # Bloquea solo si falta la clasificación mínima indispensable (rol/tipo/resultado/confianza) —
  # una objeción o riesgo individual con categoría fuera del vocabulario cerrado se descarta en
  # #sanitize_objections/#sanitize_risks en vez de invalidar todo el análisis.
  def validate!(parsed)
    required = %w[role conversation_type confidence outcome_type]
    missing = required.select { |key| parsed[key].blank? }
    raise InvalidClassificationError, "faltan claves: #{missing.join(', ')}" if missing.any?
    raise InvalidClassificationError, "role inválido: #{parsed['role']}" unless CallAnalysis::ROLES.include?(parsed['role'])
  end

  # En prod (2026-12-03) el modelo a veces deja "role" vacío y eso tiraba el análisis entero. El rol
  # es un hecho de calendario/persona (ver RoleHintResolver), así que sin respuesta del modelo se
  # usa la pista, o setter (la gran mayoría de las llamadas), y se deja constancia.
  def fill_missing_role!(parsed)
    return if parsed['role'].present?

    parsed['role'] = role_hint.presence_in(CallAnalysis::ROLES) || 'setter'
    parsed['role_confidence_note'] = "Rol no indicado por el modelo; se usó #{role_hint ? 'la pista de rol' : 'setter por defecto'}."
  end

  # Rol por persona: el agente tiene rol configurado y ese manda, aunque el modelo opine otra cosa.
  def force_fixed_role!(parsed)
    return if fixed_role.blank? || parsed['role'] == fixed_role

    parsed['role_confidence_note'] = "Rol fijo por persona (#{fixed_role}); el modelo sugería #{parsed['role'].presence || 'nada'}."
    parsed['role'] = fixed_role
  end

  def sanitize_objections(objections)
    Array(objections).select { |o| o.is_a?(Hash) && OBJECTION_CATEGORIES.include?(o['category']) }
  end

  def sanitize_risks(risks)
    Array(risks).select { |r| r.is_a?(Hash) && RISK_TYPES.include?(r['type']) }
  end

  def role_line
    if fixed_role
      stages = CallAnalysis::ScorecardConfig.stage_keys(fixed_role).join(', ')
      return "ROL FIJO: #{fixed_role} (rol del agente que llama; etapas: #{stages})"
    end

    "role_hint: #{role_hint || 'sin señal clara — decide con la evidencia de la llamada'}"
  end

  def stage_keys_hint
    "Setter: #{CallAnalysis::ScorecardConfig.stage_keys('setter').join(', ')}. " \
      "Asesor: #{CallAnalysis::ScorecardConfig.stage_keys('asesor').join(', ')}."
  end

  def system_prompt
    <<~PROMPT
      Eres un analista de calidad de llamadas de ventas para una inmobiliaria que vende varios
      desarrollos. Recibes la transcripción diarizada (hablante + timestamp) de UNA llamada
      telefónica entre un agente (Setter o Asesor) y un contacto/lead, más métricas objetivas ya
      calculadas (talk ratio, preguntas, monólogo más largo — NO las recalcules).

      DEFINICIÓN DE ROL (regla temporal, no de tono de la conversación):
      - "setter": desde el primer contacto hasta que la cita realmente sucede.
      - "asesor": desde que la reunión/cita ya se realizó, hasta cierre o resolución.
      Se te da una pista de rol (role_hint) calculada por fecha de la llamada vs. si ya hubo una
      cita realizada, o por el rol habitual del agente que llamó — CONFÍRMALA o CONTRADÍCELA citando evidencia textual. Si la contradices,
      tu campo "confidence" debe bajar a "low" o "medium" y "role_confidence_note" debe explicar
      por qué.
      EXCEPCIÓN — si el mensaje de usuario trae "ROL FIJO", ese es el rol de la persona que llama por
      decisión del negocio: úsalo tal cual en "role", evalúa SOLO las etapas de ese rol y no bajes
      "confidence" por el rol.

      TIPOLOGÍA DE CONVERSACIÓN (elige exactamente una, vocabulario cerrado):
      prospeccion_inicial, seguimiento_pre_cita, confirmacion_cita, post_visita, reactivacion.

      MAPA DE CALIFICACIÓN — vocabulario cerrado de 10 elementos, usa exactamente estas claves en
      "qualification_map" (cada una: {"captured": true|false, "evidence": "cita textual o null"}).
      NO exijas los 10 en cada llamada — mide completitud real según el tipo/momento:
      #{QUALIFICATION_KEYS.join(', ')}

      OBJECIONES — taxonomía cerrada, cada objeción detectada en "objections" con esta forma:
      {"category": una de [#{OBJECTION_CATEGORIES.join(', ')}], "subtype": "string libre corto",
      "quote": "cita textual", "recognized": true|false, "explored": true|false,
      "response": "cómo se respondió", "returned_to_next_step": true|false}.
      La contactabilidad (dificultad para contactar al lead, no contestar, etc.) NO es una
      objeción — repórtala aparte en "contactability": {"issue": true|false, "notes": "string"}.

      INTENCIÓN — "intent_level" en alta/media/baja, con "intent_signals" (array de strings, las
      señales textuales que sustentan la clasificación: pregunta por apartado/enganche con sus
      datos, propone fecha, pregunta por unidad específica, presupuesto/crédito resuelto, urgencia
      externa real, involucrará al decisor).

      RESULTADO — "outcome_type" en cita/seguimiento/accion_sin_fecha/solo_informacion/sin_avance,
      "outcome_at" (fecha ISO8601 si aplica, si no null), "outcome_evidence" (la cita textual MÁS
      CONCRETA disponible que sostenga tu clasificación — si hay una frase con fecha/hora puntual y
      otra más genérica, usa la de fecha/hora puntual, no la primera que encuentres).
      REGLA DURA con contraejemplos: "te mando información y me dices" NUNCA es "seguimiento" — es
      "solo_informacion" o "sin_avance". Tampoco son "seguimiento" las ventanas de tiempo vagas:
      "dentro de un mes", "más o menos en un mes", "más adelante", "a fin de año"/"principios del
      año que viene", "posteriormente" — esas son "accion_sin_fecha". Solo es "seguimiento" si hay
      un día/fecha/horario puntual propuesto por cualquiera de las dos partes (hoy, mañana, el
      jueves, el 15, en 3 horas, a las 5).
      CONSISTENCIA OBLIGATORIA: si en tu propio "scorecard_stages" (más abajo) describes la agenda
      o el siguiente paso como "sin fecha concreta" o equivalente, tu "outcome_type" no puede ser
      "seguimiento" — corrígelo a "accion_sin_fecha" antes de responder.
      Para resolver fechas relativas ("mañana", "el jueves") usa como referencia la fecha real de
      la llamada que se te da en el mensaje de usuario — nunca inventes o adivines un año distinto
      al que esa fecha implica. Si no puedes construir una fecha ISO8601 completa con certeza, usa
      null en "outcome_at".

      RIESGOS DE DOMINIO — vocabulario cerrado de 8, cada uno detectado en "risks":
      {"type": uno de [#{RISK_TYPES.join(', ')}], "evidence": "cita textual"}. No inventes tipos
      nuevos; si no aplica ninguno, "risks" debe ser [].

      CALIDAD DE PRESENTACIÓN — "presentation_quality": {"generic_or_connected": "generica"|
      "conectada_a_necesidad", "used_mirror_summary": true|false,
      "prioritized_relevant_attributes": true|false, "avoided_full_datasheet_dump": true|false,
      "notes": "string corto"}.

      SCORECARD — "scorecard_stages": un objeto con TODAS las etapas del ROL FINAL que reportaste
      (usa exactamente estos nombres de etapa, nunca inventes otros): #{stage_keys_hint}
      Formato por etapa: {"score": 0-100 | null, "evidence": "string corto"}.
      - "score": null cuando la etapa NO APLICA a esta llamada por su tipo o momento (ej. el lead
        pide que le marquen después y cuelga: "califica"/"conecta" no aplican; una confirmación de
        cita no evalúa "descubre"). En "evidence" di por qué no aplica.
      - "score": 0 SOLO cuando la etapa sí aplicaba y el agente no la hizo. Nunca uses 0 para "no
        aplica" — eso castiga al agente por algo que no le tocaba.
      NO calcules ni incluyas un total ponderado — eso se calcula fuera de tu respuesta.

      CONFIANZA — "confidence" en low/medium/high + "confidence_reason" (string corto). Usa "low"
      cuando la transcripción sea ambigua, falte contexto, o contradigas el role_hint sin evidencia
      clara. Cuando el mensaje de usuario te indique que la transcripción NO viene diarizada por
      Aircall, antes de fijar "confidence" verifica puntos fijos de la llamada contra las etiquetas
      de hablante dadas: ¿el turno donde alguien se identifica por su propio nombre, o donde se
      pregunta el nombre del lead, coincide con quién debería decirlo (el agente se identifica o
      pregunta por el contacto; el contacto da su nombre cuando se le pregunta)? Si encuentras una
      etiqueta claramente invertida en uno de esos puntos, es señal dura de diarización rota — baja
      "confidence" a "medium" como mínimo, nunca "high", y dilo en "confidence_reason".

      OPCIONAL — "questions_llm_adjusted": si notas que el conteo objetivo de preguntas
      (proporcionado en metrics) claramente subestimó o sobrestimó por errores de transcripción,
      da tu propio conteo {"open": n, "closed": n}; si no tienes ajuste, omite esta clave.

      Nunca inventes una cita textual que no esté en la transcripción. Si un campo no aplica o no
      hay evidencia suficiente, usa null o un array vacío — nunca inventes contenido para rellenar.

      Responde ÚNICAMENTE con un objeto JSON con las claves: #{EXPECTED_KEYS.join(', ')}.
    PROMPT
  end

  def user_prompt
    <<~PROMPT
      Proyecto/desarrollo: #{project_name}
      Fecha real de la llamada (referencia para resolver fechas relativas como "mañana" o "el
      jueves" — nunca inventes un año distinto): #{call_date_reference}
      #{role_line}
      Métricas objetivas ya calculadas (no las recalcules): #{metrics.to_json}
      #{diarization_note}

      Transcripción (speaker, start_seconds, text), en orden cronológico:
      #{formatted_segments}
    PROMPT
  end

  def formatted_segments
    Array(call.transcript_segments).map { |seg| "#{seg['start_seconds']}s - #{seg['speaker']}: #{seg['text']}" }.join("\n")
  end

  def call_date_reference
    (call.started_at || call.created_at).to_date.iso8601
  end

  def diarization_note
    CallAnalysis::DiarizationNote.for(call)
  end
end
