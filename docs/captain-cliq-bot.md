# Captain: preguntar al equipo en Zoho Cliq

Cuando el agente de IA no encuentra la respuesta en la ficha del desarrollo, ya no pasa la
conversación a un asesor de inmediato: publica la pregunta en un canal de Cliq y le dice al cliente
algo como *"Claro, permíteme preguntarle al área correspondiente. Mientras, ¿tienes otra duda o te
gustaría agendar una visita o una llamada?"*.

Cuando alguien del equipo responde desde Cliq:

1. La respuesta se guarda como **FAQ aprobada** del asistente. La próxima vez el agente ya la sabe.
2. Si el agente sigue atendiendo, la respuesta **se le manda al cliente** ("Ya me confirmaron sobre lo
   que me preguntaste: …").
3. Si la conversación ya la tomó un asesor (o se cerró la ventana de 24 h de WhatsApp), la respuesta
   queda como **nota privada** para el asesor.

Si nadie responde en el tiempo límite de la ficha (4 h por defecto), la conversación pasa a un
asesor. Si nadie del inbox está en línea, se asigna a la persona configurada en la ficha. Una
respuesta que llegue tarde se acepta igual: queda como FAQ y como nota.

## Flujo

```
Cliente ──► Agente (Captain) ──faq_lookup: no está──► tool ask_team
                                                        │
              Chatwoot ── POST CAPTAIN_CLIQ_POST_URL ──►│ Cliq #dudas-bot: card con [Responder]
                                                        │
  Equipo: [Responder] ─► función de botón "responderduda" ─► formulario
          [Enviar]    ─► función de formulario "respuestaduda"
                          └─ POST https://chat.capitalplus.mx/webhooks/cliq/team_answers
                             (header X-Chatwoot-Secret) ─► FAQ + mensaje al cliente o nota
```

## Configuración en Zoho Cliq (una sola vez)

1. **Canal:** crea el canal donde llegarán las dudas, por ejemplo `#dudas-bot`, con las personas que
   pueden responder. Anota su *unique name* (Canal → Información → "Channel unique name").
2. **Bot:** en *Bots & Tools → Bots* crea un bot (por ejemplo "Asesor IA") y agrégalo al canal.
   Anota su *unique name*.
3. **Token:** en *Bots & Tools → Webhook Tokens* genera un token (zapikey).
4. **Función de botón:** en *Bots & Tools → Functions → Create function*, tipo **Button**, nombre
   exacto `responderduda`, con este código:

   ```deluge
   // Abre el formulario para responder la duda. La referencia Q-xxxx viaja en el key del botón;
   // si no llega, se toma del texto del mensaje ("Ref: Q-xxxx").
   ref = "";
   if(target != null && target.get("key") != null)
   {
     ref = target.get("key");
   }
   if(ref == "" && message != null)
   {
     texto = message.get("text").toString();
     pos = texto.indexOf("Ref: Q-");
     if(pos >= 0)
     {
       ref = texto.subString(pos + 5).trim();
     }
   }
   return {
     "type": "form",
     "title": "Responder duda del agente",
     "name": "respuestaduda",
     "hint": "Contesta lo que escribió el cliente. La respuesta se le envía tal cual y se guarda como FAQ.",
     "button_label": "Enviar al cliente",
     "inputs": {
       {"type": "textarea", "name": "respuesta", "label": "Respuesta", "placeholder": "Ej. Sí, aceptamos pagos hasta 24 meses con 30% de enganche.", "mandatory": true, "max_length": "2000"},
       {"type": "text", "name": "pregunta", "label": "Corregir la pregunta (opcional)", "placeholder": "Solo si el resumen del agente cambió lo que preguntó el cliente", "mandatory": false, "max_length": "255"},
       {"type": "hidden", "name": "referencia", "value": ref}
     },
     "action": {"type": "invoke.function", "name": "respuestaduda"}
   };
   ```

5. **Función de formulario:** otra función, tipo **Form**, nombre exacto `respuestaduda`. Cambia
   `SECRETO` por el mismo valor que pongas en `CAPTAIN_CLIQ_INBOUND_SECRET`:

   ```deluge
   valores = form.get("values");
   nombre = (user.get("first_name") + " " + user.get("last_name")).trim();
   cuerpo = {"reference": valores.get("referencia"), "answer": valores.get("respuesta"), "answered_by": nombre};
   if(valores.get("pregunta") != null && valores.get("pregunta").trim() != "")
   {
     cuerpo.put("question", valores.get("pregunta").trim());
   }
   resp = invokeurl
   [
     url: "https://chat.capitalplus.mx/webhooks/cliq/team_answers"
     type: POST
     parameters: cuerpo.toString()
     headers: {"Content-Type": "application/json", "X-Chatwoot-Secret": "SECRETO"}
     detailed: true
   ];
   codigo = resp.get("responseCode");
   mensaje = "No se pudo enviar la respuesta (código " + codigo + ").";
   if(resp.get("responseText") != null)
   {
     respuesta = resp.get("responseText").toMap();
     if(respuesta.get("message") != null)
     {
       mensaje = respuesta.get("message");
     }
   }
   estado = "failure";
   if(codigo == 200)
   {
     estado = "success";
   }
   return {"type": "banner", "text": mensaje, "status": estado};
   ```

## Configuración en Chatwoot

1. **Super Admin → Configuraciones de la app → Captain:**
   - `CAPTAIN_CLIQ_POST_URL`:
     `https://cliq.zoho.com/api/v2/channelsbyname/<canal>/message?bot_unique_name=<bot>&zapikey=<token>`
   - `CAPTAIN_CLIQ_INBOUND_SECRET`: una cadena larga y aleatoria, la misma de la función `respuestaduda`.
2. **Captain → Desarrollos → Editar ficha:**
   - activa "Preguntar al equipo en Zoho Cliq…";
   - define el tiempo límite en horas (4 por defecto, entre 5 min y 72 h);
   - elige a quién se asignan los handoffs cuando nadie del inbox está en línea.
3. **Captain → Settings → Guardrails** del asistente: cambia la regla de "no sé la respuesta" por:
   *"Si te preguntan algo que no está en tu información, no lo inventes: usa ask_team y dile al
   cliente que lo confirmas con el área correspondiente; pregúntale si tiene otra duda o si le
   gustaría agendar una visita o llamada. Solo pasa a un asesor si el cliente lo pide o quiere
   agendar."*

El tool `ask_team` solo se le ofrece al agente cuando la ficha lo tiene activo y las dos
configuraciones de Cliq existen. Si Cliq falla al publicar, el agente le ofrece un asesor al
cliente, como antes.

## Prueba

1. Desde un teléfono piloto pregunta algo que no esté en la ficha ("¿aceptan pagos a 24 meses?").
2. Debe llegar la card a `#dudas-bot` y la nota "🤖 Pregunté al equipo en Cliq" a la conversación.
3. *Responder* → escribe la respuesta → *Enviar al cliente*. Cliq muestra "✅ Enviada al cliente y
   guardada como FAQ" y el cliente recibe la respuesta.
4. Captain → FAQs: aparece la pregunta con la respuesta del equipo.
5. Si la misma referencia se responde dos veces, Cliq muestra "Esta pregunta ya fue respondida por …".
