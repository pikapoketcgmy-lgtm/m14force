import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
const normPhone = (p: unknown) => {
  let d = String(p ?? "").replace(/\D/g, "");
  if (d.startsWith("0")) d = "6" + d;
  return d.length >= 9 && d.length <= 15 ? d : null;
};
const mail = (phone: string) => `${phone}@m14force.app`;
const num = (v: unknown, def: number) => (Number.isFinite(Number(v)) && Number(v) >= 0 ? Number(v) : def);

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const body = await req.json();
    const action = body?.action;
    const adminCount = async () => {
      const { count } = await admin.from("profiles").select("id", { count: "exact", head: true }).eq("role", "admin");
      return count ?? 0;
    };
    const create = async (role: string) => {
      const phone = normPhone(body.phone);
      const name = String(body.name ?? "").trim().slice(0, 60);
      const password = String(body.password ?? "");
      if (!phone) return json({ error: "phone" }, 400);
      if (!name) return json({ error: "name" }, 400);
      if (password.length < 6) return json({ error: "password" }, 400);
      const { data, error } = await admin.auth.admin.createUser({ email: mail(phone), password, email_confirm: true });
      if (error || !data?.user) {
        const exists = /already|registered|exists/i.test(error?.message ?? "");
        return json({ error: exists ? "exists" : "create", detail: error?.message }, 400);
      }
      const id = data.user.id;
      const { error: e2 } = await admin.from("profiles").insert({ id, role, name, phone });
      if (e2) {
        await admin.auth.admin.deleteUser(id);
        return json({ error: /duplicate/i.test(e2.message) ? "exists" : "create", detail: e2.message }, 400);
      }
      if (role === "guard") {
        const p = body.pay ?? {};
        await admin.from("guard_pay").insert({
          guard_id: id, salary: num(p.salary, 0), std_hours: Math.max(1, num(p.std_hours, 8)),
          ot_rate: num(p.ot_rate, 20), trip_rate: num(p.trip_rate, 200),
        });
      }
      return json({ id });
    };

    if (action === "status") return json({ hasAdmin: (await adminCount()) > 0 });
    if (action === "bootstrap") {
      if ((await adminCount()) > 0) return json({ error: "has_admin" }, 403);
      return await create("admin");
    }

    const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
    const { data: u } = await admin.auth.getUser(token);
    if (!u?.user) return json({ error: "unauthorized" }, 401);
    const { data: me } = await admin.from("profiles").select("role").eq("id", u.user.id).maybeSingle();
    if (me?.role !== "admin") return json({ error: "forbidden" }, 403);

    if (action === "create") {
      const role = body.role;
      if (role !== "guard" && role !== "client" && role !== "admin") return json({ error: "role" }, 400);
      return await create(role);
    }
    if (action === "password") {
      const password = String(body.password ?? "");
      if (password.length < 6) return json({ error: "password" }, 400);
      const { error } = await admin.auth.admin.updateUserById(String(body.id), { password });
      return error ? json({ error: "update", detail: error.message }, 400) : json({ ok: true });
    }
    if (action === "delete") {
      if (body.id === u.user.id) return json({ error: "self" }, 400);
      // A guard who has shifts is kept as inactive (sign-in blocked) so past months still bill and pay correctly.
      const id = String(body.id);
      const { data: tp } = await admin.from("profiles").select("role").eq("id", id).maybeSingle();
      const { count } = await admin.from("shifts").select("id", { count: "exact", head: true }).eq("guard_id", id);
      if (tp?.role === "guard" && (count ?? 0) > 0) {
        const { error: eb } = await admin.auth.admin.updateUserById(id, { ban_duration: "876000h" });
        if (eb) return json({ error: "delete", detail: eb.message }, 400);
        await admin.from("shifts").update({ clock_out: new Date().toISOString() }).eq("guard_id", id).is("clock_out", null);
        await admin.from("job_guards").delete().eq("guard_id", id);
        const { error: ep } = await admin.from("profiles").update({ active: false }).eq("id", id);
        return ep ? json({ error: "delete", detail: ep.message }, 400) : json({ ok: true, kept: true });
      }
      const { error } = await admin.auth.admin.deleteUser(id);
      return error ? json({ error: "delete", detail: error.message }, 400) : json({ ok: true });
    }
    return json({ error: "action" }, 400);
  } catch (e) {
    return json({ error: "server", detail: String((e as Error)?.message ?? e) }, 500);
  }
});
