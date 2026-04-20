import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { SignJWT, importPKCS8 } from "npm:jose@5.9.6";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const supabaseUrl = Deno.env.get("APP_SUPABASE_URL") ?? "";
    const anonKey = Deno.env.get("APP_SUPABASE_ANON_KEY") ?? "";
    const serviceRoleKey = Deno.env.get("APP_SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const firebaseProjectId = Deno.env.get("FIREBASE_PROJECT_ID") ?? "";
    const firebaseClientEmail = Deno.env.get("FIREBASE_CLIENT_EMAIL") ?? "";
    const firebasePrivateKey = Deno.env.get("FIREBASE_PRIVATE_KEY") ?? "";

    if (
      !supabaseUrl || !anonKey || !serviceRoleKey || !firebaseProjectId ||
      !firebaseClientEmail || !firebasePrivateKey
    ) {
      return new Response(
        JSON.stringify({ error: "Faltan variables de entorno en la funcion." }),
        {
          status: 500,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    const authHeader = req.headers.get("Authorization") ?? "";
    const clientWithUser = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const {
      data: { user },
    } = await clientWithUser.auth.getUser();

    if (!user) {
      return new Response(JSON.stringify({ error: "No autorizado." }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const body = await req.json().catch(() => ({}));
    const workerName = String(body?.worker_name ?? "Un trabajador");
    /** Sin `event` se asume desconexion (compatibilidad con clientes antiguos). */
    const event = String(body?.event ?? "disconnect");
    const baseName = String(body?.base_name ?? "la base");

    const workerOnlyEvents = new Set([
      "disconnect",
      "app_open",
      "tracking_on",
      "stationary",
      "geofence_enter",
      "geofence_exit",
    ]);

    /** Coincide con roles en app (auth): worker | trabajador | admin | administrador */
    const rawRole = String(user.user_metadata?.role ?? "").toLowerCase().trim();
    const isWorkerRole = rawRole === "worker" || rawRole === "trabajador";

    if (workerOnlyEvents.has(event)) {
      if (!isWorkerRole) {
        return new Response(JSON.stringify({ error: "Solo trabajadores." }), {
          status: 403,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }
    }

    const adminClient = createClient(supabaseUrl, serviceRoleKey);
    const { data: rows, error } = await adminClient
      .from("admin_device_tokens")
      .select("fcm_token");

    if (error) throw error;

    const tokens = (rows ?? [])
      .map((r) => r.fcm_token as string)
      .filter((t) => !!t);

    if (tokens.length === 0) {
      return new Response(JSON.stringify({ sent: 0 }), {
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const accessToken = await getFirebaseAccessToken({
      clientEmail: firebaseClientEmail,
      privateKey: firebasePrivateKey,
    });

    const sendResults = await Promise.allSettled(
      tokens.map((token) =>
        sendV1Notification({
          accessToken,
          projectId: firebaseProjectId,
          token,
          workerName,
          event,
          baseName,
        })
      ),
    );

    const ok = sendResults.filter((r) => r.status === "fulfilled").length;
    const failed = sendResults.length - ok;
    return new Response(
      JSON.stringify({
        sent: ok,
        failed,
        total_tokens: tokens.length,
      }),
      {
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  } catch (e) {
    return new Response(
      JSON.stringify({ error: e instanceof Error ? e.message : String(e) }),
      {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  }
});

async function getFirebaseAccessToken(
  { clientEmail, privateKey }: { clientEmail: string; privateKey: string },
): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const normalizedPrivateKey = privateKey.replace(/\\n/g, "\n");
  const signer = await importPKCS8(normalizedPrivateKey, "RS256");

  const jwt = await new SignJWT({
    scope: "https://www.googleapis.com/auth/firebase.messaging",
  })
    .setProtectedHeader({ alg: "RS256", typ: "JWT" })
    .setIssuer(clientEmail)
    .setSubject(clientEmail)
    .setAudience("https://oauth2.googleapis.com/token")
    .setIssuedAt(now)
    .setExpirationTime(now + 3600)
    .sign(signer);

  const tokenRes = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt,
    }),
  });

  if (!tokenRes.ok) {
    const details = await tokenRes.text();
    throw new Error(`No se pudo obtener access token FCM v1: ${details}`);
  }

  const data = await tokenRes.json();
  const accessToken = String(data?.access_token ?? "");
  if (!accessToken) {
    throw new Error("Access token FCM v1 vacio.");
  }
  return accessToken;
}

function notificationCopy(
  event: string,
  workerName: string,
  baseName: string,
): { title: string; body: string; dataType: string } {
  switch (event) {
    case "app_open":
      return {
        title: "Trabajador conectado",
        body: `${workerName} se conecto a Fleet Control.`,
        dataType: "worker_app_open",
      };
    case "tracking_on":
      return {
        title: "Seguimiento activo",
        body: `${workerName} activo el envio de ubicacion.`,
        dataType: "worker_tracking_on",
      };
    case "stationary":
      return {
        title: "Trabajador inmovil",
        body:
          `${workerName} lleva mas de 20 minutos sin movimiento apreciable (deberia estar en ruta).`,
        dataType: "worker_stationary",
      };
    case "geofence_enter":
      return {
        title: "Entrada a base",
        body: `${workerName} entro a ${baseName}.`,
        dataType: "worker_geofence_enter",
      };
    case "geofence_exit":
      return {
        title: "Salida de base",
        body: `${workerName} salio de ${baseName}.`,
        dataType: "worker_geofence_exit",
      };
    case "disconnect":
      return {
        title: "Trabajador desconectado",
        body: `${workerName} dejo de enviar ubicacion.`,
        dataType: "worker_disconnected",
      };
    default:
      return {
        title: "Trabajador desconectado",
        body: `${workerName} dejo de enviar ubicacion.`,
        dataType: "worker_disconnected",
      };
  }
}

async function sendV1Notification(
  {
    accessToken,
    projectId,
    token,
    workerName,
    event,
    baseName,
  }: {
    accessToken: string;
    projectId: string;
    token: string;
    workerName: string;
    event: string;
    baseName: string;
  },
) {
  const copy = notificationCopy(event, workerName, baseName);
  const dataPayload: Record<string, string> = {
    type: copy.dataType,
    worker_name: workerName,
    sent_at: new Date().toISOString(),
  };
  if (event === "geofence_enter" || event === "geofence_exit") {
    dataPayload.base_name = baseName;
  }
  const response = await fetch(
    `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`,
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${accessToken}`,
      },
      body: JSON.stringify({
        message: {
          token,
          notification: {
            title: copy.title,
            body: copy.body,
          },
          data: dataPayload,
          android: {
            priority: "HIGH",
          },
          apns: {
            headers: {
              "apns-priority": "10",
            },
          },
        },
      }),
    },
  );

  if (!response.ok) {
    const details = await response.text();
    throw new Error(`FCM v1 error: ${details}`);
  }
}
