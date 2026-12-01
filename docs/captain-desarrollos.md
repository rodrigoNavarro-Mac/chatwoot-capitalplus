# Captain (agente de IA) en lugar de los bots de flujos

Cada inbox de ventas tenía un bot de flujos (`AgentBot` `internal_flow`). Captain lo reemplaza y
usa como base de conocimiento las **variables del mismo bot** más una **ficha de desarrollo**
(Captain → Desarrollos) con lo que el bot no tiene.

## Cómo funciona
- `Captain::Development` (una por bot) arma un markdown determinista: variables del bot +
  `extra_details` + `notes`. `Captain::Developments::SyncJob` lo guarda como un documento markdown
  del asistente. Captain genera las FAQs (`ResponseBuilderJob`), y el agente las consulta con `faq_lookup`.
- Si cambian las variables del bot (Ajustes → Bots) o la ficha, el documento se actualiza y las FAQs se
  regeneran. Las FAQs editadas a mano se conservan.
- Paridad con el flujo (solo en asistentes con ficha):
  - El primer mensaje busca el lead en Zoho (`AgentBots::ZohoLeadLookupService`) para saludar por su nombre.
  - El tool `save_lead_info` guarda `nombre`, `razon_compra`, `plazo`, `horario_visita` y `horario_llamada`
    con las mismas llaves que el flujo, y deja la nota del lead.
  - El tool `register_opt_out` hace la baja: Zoho `Descartado`, exclusión de campañas y resolver la conversación.
  - Cuando empieza el horario laboral, la conversación pasa a los asesores sin respuesta del bot.
  - La reactivación de 20 a 23 h usa el `reactivation.message` del bot.
  - Nota privada `/ia`: regresa la conversación al asistente.
- Corte por inbox: el `AgentBotInbox` queda **inactivo, no se borra**, así que `Inbox#development_key`
  (Zoho, Revenue Intelligence, plantillas) sigue funcionando.

## Configuración (una vez)
1. Super Admin → Installation Config:
   - `CAPTAIN_OPEN_AI_API_KEY`: la key de OpenAI.
   - `CAPTAIN_OPEN_AI_ENDPOINT`: vacío.
   - `CAPTAIN_CLOUD_PLAN_LIMITS`: vacío (si se llena sin plan, los límites quedan en 0).
2. Cuenta: activar `captain_integration` y poner el override de modelo `assistant`
   (Captain → Preferencias). Sin override se usa `gpt-5.2` fijo.
3. Reiniciar rails y sidekiq (`config/initializers/ai_agents.rb` lee la config al arrancar).
4. Crear un asistente por desarrollo y configurarlo:
   - **Horario:** `outside_business_hours`. Revisar la zona horaria y el horario del inbox.
   - **Citas** (`feature_citation`): off.
   - **`handoff_message`:** "Te comunico con uno de nuestros asesores, en cuanto pueda te escribe 🙂".
   - **Response guidelines:**
     - Escribe como asesor por WhatsApp: cálido, español de México, tuteo, mensajes cortos, sin markdown ni listas largas.
     - Máximo una pregunta por mensaje. Usa el nombre del cliente si lo sabes.
     - No digas que eres IA salvo que te lo pregunten directamente.
     - Tu objetivo es resolver dudas y llevar al cliente a agendar una visita, llamada o videollamada.
     - De forma natural y sin interrogatorio, averigua el motivo de compra y el plazo; guárdalos con save_lead_info en cuanto los sepas.
     - Si quiere visita, llamada o videollamada: pregunta día y horario, guárdalos con save_lead_info y usa handoff sin pedir confirmación.
     - Si pide hablar con una persona: handoff inmediato.
     - Si pide no recibir más mensajes o dice claramente que ya no le interesa: register_opt_out.
   - **Guardrails:**
     - No inventes precios, descuentos, disponibilidad, superficies ni fechas fuera de tus tools.
     - No des asesoría legal, fiscal ni de crédito.
     - Si el precio dice "sujeto a cotización", ofrece que un asesor lo cotice.

## Piloto con pocas personas (sin apagar el flujo)
1. `rake 'captain:developments:bootstrap[2]'` y asignar el asistente a la ficha (Captain → Desarrollos).
2. En la ficha, en "Piloto (teléfonos de prueba)", poner los teléfonos que van a probar, uno por línea.
3. El bot de flujos sigue activo para todos. Solo esos teléfonos los contesta Captain, fuera del horario
   laboral, en conversaciones `pending` donde no haya contestado un asesor. En horario laboral el flujo
   hace su handoff normal.
4. **No** se corre `switch_inbox` durante el piloto, porque ligar el asistente al inbox cambiaría el
   comportamiento de todas las conversaciones.
5. Para quitar a alguien del piloto, se borra su teléfono. Para terminar el piloto, se vacía la lista.

Limitaciones del piloto: no se manda la reactivación de 20 a 23 h, y el handoff a mitad de la plática
(cuando empieza el horario laboral) lo hace el flujo con el siguiente mensaje del cliente.

## Corte de un inbox
```bash
cdc exec rails bundle exec rake 'captain:developments:bootstrap[2]'   # fichas desde los bots (idempotente)
cdc exec rails bundle exec rake 'captain:switch_inbox[3,<assistant_id>]'
# revertir:
cdc exec rails bundle exec rake 'captain:rollback_inbox[3]'
```
Orden sugerido: inbox 3 (777), una semana de observación, y luego Amura (5) y Fuego (1).
