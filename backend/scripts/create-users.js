const { createClient } = require("@supabase/supabase-js");

const supabaseUrl = process.env.SUPABASE_URL;
const supabaseSecret = process.env.SUPABASE_SERVICE_ROLE_KEY;

if (!supabaseUrl || !supabaseSecret) {
  console.error(
    "Faltan variables SUPABASE_URL o SUPABASE_SERVICE_ROLE_KEY para crear usuarios.",
  );
  process.exit(1);
}

const supabase = createClient(supabaseUrl, supabaseSecret, {
  auth: {
    autoRefreshToken: false,
    persistSession: false,
  },
});

const usersToCreate = [
  { email: "admin@empresa.com", password: "Admin12345!", role: "admin" },
  { email: "trabajador1@empresa.com", password: "Trab12345!", role: "worker" },
  { email: "trabajador2@empresa.com", password: "Trab12345!", role: "worker" },
];

async function getAllUsers() {
  let page = 1;
  const perPage = 200;
  const allUsers = [];

  while (true) {
    const { data, error } = await supabase.auth.admin.listUsers({
      page,
      perPage,
    });

    if (error) throw error;

    const batch = data?.users ?? [];
    allUsers.push(...batch);

    if (batch.length < perPage) break;
    page += 1;
  }

  return allUsers;
}

async function upsertUser({ email, password, role }) {
  const existingUsers = await getAllUsers();
  const found = existingUsers.find(
    (user) => (user.email ?? "").toLowerCase() === email.toLowerCase(),
  );

  if (found) {
    const { error } = await supabase.auth.admin.updateUserById(found.id, {
      password,
      email_confirm: true,
      user_metadata: {
        ...(found.user_metadata ?? {}),
        role,
      },
    });

    if (error) throw error;
    return `Actualizado: ${email} -> ${role}`;
  }

  const { error } = await supabase.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { role },
  });

  if (error) throw error;
  return `Creado: ${email} -> ${role}`;
}

async function main() {
  for (const user of usersToCreate) {
    const result = await upsertUser(user);
    console.log(result);
  }
  console.log("Usuarios de prueba listos.");
}

main().catch((error) => {
  console.error("Error creando usuarios:", error.message ?? error);
  process.exit(1);
});
