import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "https://ahned-515.github.io",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json; charset=utf-8" },
  });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization") ?? "";
  const token = authorization.replace(/^Bearer\s+/i, "");
  if (!token || token === authorization) return json({ error: "يلزم تسجيل الدخول." }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const gatewayKey = Deno.env.get("AI_GATEWAY_API_KEY");
  if (!supabaseUrl || !anonKey) return json({ error: "إعدادات المصادقة غير مكتملة." }, 500);
  if (!gatewayKey) return json({ error: "خدمة الذكاء الاصطناعي لم تُضبط بعد." }, 503);

  const supabase = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: { user }, error: authError } = await supabase.auth.getUser(token);
  if (authError || !user) return json({ error: "جلسة الدخول غير صالحة." }, 401);

  const { data: profile, error: profileError } = await supabase
    .from("profiles")
    .select("role,is_active")
    .eq("id", user.id)
    .maybeSingle();

  const roles = ["system_admin", "principal", "attendance_officer", "class_officer"];
  if (profileError || !profile || profile.is_active !== true || !roles.includes(profile.role)) {
    return json({ error: "الحساب غير مصرح له باستخدام المساعد." }, 403);
  }

  let body: { messages?: unknown };
  try { body = await req.json(); } catch { return json({ error: "صيغة الطلب غير صحيحة." }, 400); }
  if (!Array.isArray(body.messages) || body.messages.length < 1 || body.messages.length > 8) {
    return json({ error: "أرسل من رسالة واحدة إلى 8 رسائل." }, 400);
  }

  const messages = body.messages.map((item) => {
    if (!item || typeof item !== "object") return null;
    const m = item as { role?: unknown; content?: unknown };
    if (!["user", "assistant"].includes(String(m.role)) || typeof m.content !== "string") return null;
    if (m.content.length > 1500) return null;
    return { role: m.role as "user" | "assistant", content: m.content };
  });
  if (messages.some((m) => m === null) || messages[messages.length - 1]?.role !== "user") {
    return json({ error: "الرسائل المرسلة غير صالحة." }, 400);
  }

  const systemPrompt = `أنت "مساعد الحسينية الذكي" لمدرسة الحسينية الثانوية العسكرية، العام الدراسي 2026/2027.
أجب بالعربية الواضحة وبأسلوب عملي مختصر. ساعد في إجراءات الحضور والغياب، إعداد التقارير والنماذج والتعاميم، وتنظيم العمل المدرسي.
أنت مساعد إرشادي فقط: لا تدّعِ أنك قرأت قاعدة بيانات المدرسة أو تحققت من سجلاتها؛ لا توجد بيانات طلاب أو تقارير مرفقة بك في هذه المحادثة.
لا تطلب ولا تعالج أسماء الطلاب أو أرقام أولياء الأمور أو كلمات المرور أو أي بيانات شخصية. إذا أرسل المستخدم بيانات شخصية، اطلب منه حذفها واستخدم وصفًا عامًا بدلًا منها.
لا تعتمد حضورًا أو غيابًا، ولا تعدّل أو تحذف سجلات، ولا تمنح صلاحيات. يجب أن ينفذ المسؤول البشري أي إجراء رسمي بعد مراجعته.
إذا سُئلت عن معلومات غير متاحة، وضّح ذلك ولا تخمّن.`;

  try {
    const upstream = await fetch("https://ai-gateway.vercel.sh/v1/chat/completions", {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${gatewayKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        model: "openai/gpt-6-astra",
        messages: [{ role: "system", content: systemPrompt }, ...messages],
        max_tokens: 700,
        temperature: 0.4,
      }),
    });
    if (!upstream.ok) {
      console.error("AI Gateway returned", upstream.status, await upstream.text());
      return json({ error: "تعذر الحصول على رد من مزود الذكاء الاصطناعي." }, 502);
    }
    const result = await upstream.json();
    const reply = result?.choices?.[0]?.message?.content;
    if (typeof reply !== "string" || !reply.trim()) return json({ error: "وصل رد غير صالح." }, 502);
    return json({ reply: reply.trim() });
  } catch (error) {
    console.error("AI assistant error", error);
    return json({ error: "حدث خطأ أثناء الاتصال بخدمة الذكاء الاصطناعي." }, 502);
  }
});
