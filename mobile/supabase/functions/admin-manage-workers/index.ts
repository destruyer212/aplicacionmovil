import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

type ProfileRow = {
  id: string;
  full_name?: string | null;
  phone?: string | null;
  email?: string | null;
  job_title?: string | null;
  notes?: string | null;
  employee_code?: string | null;
  account_status?: string | null;
};

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function isAdminUser(user: { user_metadata?: { role?: unknown } } | null): boolean {
  const r = user?.user_metadata?.role;
  return String(r ?? "").toLowerCase() === "admin";
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return json({ error: "Metodo no permitido." }, 405);
  }

  const supabaseUrl = Deno.env.get("APP_SUPABASE_URL") ?? "";
  const anonKey = Deno.env.get("APP_SUPABASE_ANON_KEY") ?? "";
  const serviceRoleKey = Deno.env.get("APP_SUPABASE_SERVICE_ROLE_KEY") ?? "";

  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    return json({ error: "Faltan secretos de Supabase en la funcion." }, 500);
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
  });

  const {
    data: { user },
  } = await userClient.auth.getUser();

  if (!user || !isAdminUser(user)) {
    return json({ error: "Solo administradores pueden usar esta funcion." }, 403);
  }

  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  let body: Record<string, unknown>;
  try {
    body = (await req.json()) as Record<string, unknown>;
  } catch {
    return json({ error: "JSON invalido." }, 400);
  }

  const action = String(body.action ?? "");

  try {
    switch (action) {
      case "list": {
        const workers = await listWorkersMerged(adminClient);
        return json({ workers });
      }
      case "create": {
        const email = String(body.email ?? "").trim().toLowerCase();
        const password = String(body.password ?? "");
        const full_name = String(body.full_name ?? "").trim();
        const phone = String(body.phone ?? "").trim();
        const job_title = String(body.job_title ?? "").trim();
        const notes = String(body.notes ?? "").trim();
        const employee_code = String(body.employee_code ?? "").trim();

        if (!email || !password || password.length < 8) {
          return json(
            {
              error:
                "Correo obligatorio y contraseña de al menos 8 caracteres.",
            },
            400,
          );
        }
        if (!full_name) {
          return json({ error: "Nombre completo obligatorio." }, 400);
        }

        const { data: created, error: cErr } = await adminClient.auth.admin
          .createUser({
            email,
            password,
            email_confirm: true,
            user_metadata: { role: "worker" },
          });

        if (cErr || !created.user) {
          return json(
            { error: cErr?.message ?? "No se pudo crear el usuario." },
            400,
          );
        }

        const uid = created.user.id;
        const { error: pErr } = await adminClient.from("profiles").upsert(
          {
            id: uid,
            email,
            full_name,
            phone: phone || null,
            job_title: job_title || null,
            notes: notes || null,
            employee_code: employee_code || null,
            account_status: "active",
            updated_at: new Date().toISOString(),
          },
          { onConflict: "id" },
        );

        if (pErr) {
          await adminClient.auth.admin.deleteUser(uid);
          return json({ error: pErr.message }, 400);
        }

        return json({ ok: true, user_id: uid });
      }
      case "update": {
        const user_id = String(body.user_id ?? "");
        if (!user_id) return json({ error: "user_id requerido." }, 400);

        const { data: target } = await adminClient.auth.admin.getUserById(
          user_id,
        );
        const tr = target?.user?.user_metadata?.role;
        if (String(tr ?? "").toLowerCase() !== "worker") {
          return json({ error: "Solo se pueden editar cuentas de trabajador." }, 400);
        }

        const emailForAuth = String(body.email ?? "").trim().toLowerCase();
        if (!emailForAuth) {
          return json({ error: "Correo requerido." }, 400);
        }

        const passwordRaw = body.password;
        const full_name = String(body.full_name ?? "").trim();
        const phone = String(body.phone ?? "").trim();
        const job_title = String(body.job_title ?? "").trim();
        const notes = String(body.notes ?? "").trim();
        const employee_code = String(body.employee_code ?? "").trim();

        const updateAuth: { email: string; password?: string } = {
          email: emailForAuth,
        };

        if (passwordRaw !== undefined && passwordRaw !== null) {
          const pw = String(passwordRaw);
          if (pw.length > 0) {
            if (pw.length < 8) {
              return json({ error: "La contraseña debe tener al menos 8 caracteres." }, 400);
            }
            updateAuth.password = pw;
          }
        }

        const { error: uErr } = await adminClient.auth.admin.updateUserById(
          user_id,
          updateAuth,
        );
        if (uErr) return json({ error: uErr.message }, 400);

        const profileRow: Record<string, unknown> = {
          id: user_id,
          email: emailForAuth,
          full_name: full_name || null,
          phone: phone || null,
          job_title: job_title || null,
          notes: notes || null,
          employee_code: employee_code || null,
          updated_at: new Date().toISOString(),
        };

        const { error: prErr } = await adminClient.from("profiles").upsert(
          profileRow,
          { onConflict: "id" },
        );

        if (prErr) return json({ error: prErr.message }, 400);

        return json({ ok: true });
      }
      case "set_status": {
        const user_id = String(body.user_id ?? "");
        const suspended = Boolean(body.suspended);
        if (!user_id) return json({ error: "user_id requerido." }, 400);

        const { data: target } = await adminClient.auth.admin.getUserById(
          user_id,
        );
        const tr = target?.user?.user_metadata?.role;
        if (String(tr ?? "").toLowerCase() !== "worker") {
          return json({ error: "Solo cuentas de trabajador." }, 400);
        }

        const { error: bErr } = await adminClient.auth.admin.updateUserById(
          user_id,
          {
            ban_duration: suspended ? "876000h" : "none",
          },
        );

        if (bErr) return json({ error: bErr.message }, 400);
        const { error: profileErr } = await adminClient.from("profiles").upsert(
          {
            id: user_id,
            account_status: suspended ? "inactive" : "active",
            updated_at: new Date().toISOString(),
          },
          { onConflict: "id" },
        );
        if (profileErr) return json({ error: profileErr.message }, 400);
        return json({ ok: true });
      }
      case "delete": {
        const user_id = String(body.user_id ?? "");
        if (!user_id) return json({ error: "user_id requerido." }, 400);

        if (user_id === user.id) {
          return json({ error: "No puedes eliminar tu propia cuenta." }, 400);
        }

        const { data: target } = await adminClient.auth.admin.getUserById(
          user_id,
        );
        const tr = target?.user?.user_metadata?.role;
        if (String(tr ?? "").toLowerCase() !== "worker") {
          return json({ error: "Solo se pueden eliminar trabajadores." }, 400);
        }

        const { error: dErr } = await adminClient.auth.admin.deleteUser(user_id);
        if (dErr) return json({ error: dErr.message }, 400);
        return json({ ok: true });
      }
      default:
        return json({ error: "Accion no reconocida." }, 400);
    }
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    return json({ error: msg }, 500);
  }
});

async function listWorkersMerged(
  adminClient: ReturnType<typeof createClient>,
): Promise<unknown[]> {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const all: any[] = [];
  let page = 1;
  const perPage = 200;

  while (true) {
    const { data, error } = await adminClient.auth.admin.listUsers({
      page,
      perPage,
    });
    if (error) throw error;
    const batch = data.users ?? [];
    for (const u of batch) all.push(u);
    if (batch.length < perPage) break;
    page += 1;
  }

  const workers = all.filter((u) => {
    const r = (u.user_metadata as Record<string, unknown> | undefined)?.role;
    return String(r ?? "").toLowerCase() === "worker";
  });

  const ids = workers.map((w) => w.id);
  const profById = new Map<string, ProfileRow>();

  if (ids.length > 0) {
    const { data: profRows, error: pErr } = await adminClient
      .from("profiles")
      .select("*")
      .in("id", ids);

    if (pErr) throw pErr;
    for (const row of profRows ?? []) {
      const r = row as ProfileRow;
      profById.set(r.id, r);
    }
  }

  return workers.map((u) => {
    const p = profById.get(u.id);
    const bannedUntil = u.banned_until ?? null;
    const suspended = bannedUntil != null &&
      new Date(bannedUntil).getTime() > Date.now();
    const accountStatus = (p?.account_status ?? "").toLowerCase() === "inactive" ||
        suspended
      ? "inactive"
      : "active";

    return {
      id: u.id,
      email: u.email ?? "",
      created_at: u.created_at,
      full_name: p?.full_name ?? "",
      phone: p?.phone ?? "",
      job_title: p?.job_title ?? "",
      notes: p?.notes ?? "",
      employee_code: p?.employee_code ?? "",
      account_status: accountStatus,
      suspended,
      banned_until: bannedUntil ?? null,
    };
  });
}
