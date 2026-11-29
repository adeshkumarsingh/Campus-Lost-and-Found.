const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
};
function reply(status: number, body: unknown) {
  return Response.json(body, { status, headers: cors });
}
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "POST") return reply(405, {});
  const authorization = req.headers.get("authorization");
  if (!authorization) return reply(401, {});
  try {
    const scope = await fetch(Deno.env.get("SUPABASE_URL") + "/rest/v1/rpc/campus_account_scope", {
      method: "POST", headers: { authorization, apikey: Deno.env.get("SUPABASE_ANON_KEY")!, "Content-Type": "application/json" }, body: "{}",
    });
    if (!scope.ok || !(await scope.json()).some((r: {account_role: string}) => r.account_role === "student")) return reply(403, {});
    const { message, conversation, language, history } = await req.json();
    if (typeof message !== "string" || !message.trim() || message.length > 600) return reply(400, {});
    const model = Deno.env.get("GEMINI_MODEL") || "gemini-3.1-flash-lite";
    const languages: Record<string, string> = { "en-IN": "English", "hi-IN": "Hindi", "pa-IN": "Punjabi (Gurmukhi)", "ta-IN": "Tamil", "te-IN": "Telugu" };
    const chat = conversation === true;
    const context = chat && Array.isArray(history) ? history.slice(-8).filter(turn =>
      turn && ["user", "model"].includes(turn.role) && typeof turn.text === "string"
    ).map(turn => ({ role: turn.role, parts: [{ text: turn.text.slice(0, 600) }] })) : [];
    const result = await fetch("https://generativelanguage.googleapis.com/v1beta/models/" + encodeURIComponent(model) + ":generateContent", {
      method: "POST", signal: AbortSignal.timeout(25000),
      headers: { "Content-Type": "application/json", "x-goog-api-key": Deno.env.get("GEMINI_API_KEY")! },
      body: JSON.stringify({
        systemInstruction: { parts: [{ text: chat
          ? "You are the CampusFind campus lost-and-found voice assistant. Reply briefly in " + (languages[language] || "English") + ". Continue the conversation using prior turns. Explain campus search, lost reports, and security office collection. You cannot see listings or submit claims in conversation mode. Never invent matches or claim actions were completed. Return JSON with one string field reply."
          : "Extract lost item details in English from the student's language. Return JSON with string fields keyword (short searchable item noun), title, location, color, description. Use empty strings for unknown facts. Omit personal information and private identifiers." }] },
        contents: [...context, { role: "user", parts: [{ text: message }] }],
        generationConfig: { responseMimeType: "application/json", maxOutputTokens: 1024 },
      }),
    });
    if (!result.ok) {
      console.warn("Gemini request failed", result.status, model);
      return reply(result.status === 429 ? 429 : 503, { error: "Gemini request failed" });
    }
    const response = await result.json();
    const parsed = JSON.parse(response.candidates[0].content.parts.at(-1).text);
    if (chat) return typeof parsed.reply === "string" && parsed.reply.trim()
      ? reply(200, { reply: parsed.reply.trim().slice(0, 600) }) : reply(502, {});
    const fields: Record<string,string> = {};
    for (const key of ["keyword","title","location","color","description"]) {
      fields[key] = typeof parsed[key] === "string" ? parsed[key].trim().slice(0,600) : "";
    }
    return reply(200, fields);
  } catch { return reply(503, {}); }
});
