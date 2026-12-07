import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, PATCH, OPTIONS",
  "Content-Type": "application/json",
};

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const admin = createClient(supabaseUrl, serviceRoleKey);
const validRoles = new Set(["admin", "manager", "user"]);

const respond = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: corsHeaders });

async function authorize(req: Request) {
  const header = req.headers.get("Authorization") ?? "";
  if (!header.startsWith("Bearer ")) return { error: respond({ error: "Autenticação necessária." }, 401) };
  const { data: { user }, error: authError } = await admin.auth.getUser(header.slice(7));
  if (authError || !user) return { error: respond({ error: "Sessão inválida." }, 401) };

  const { data: profile, error: profileError } = await admin
    .from("profiles")
    .select("id, organization_id, role, full_name")
    .eq("id", user.id)
    .maybeSingle();

  if (profileError || !profile) return { error: respond({ error: "Perfil não encontrado." }, 403) };
  if (profile.role !== "admin") return { error: respond({ error: "Apenas administradores podem gerenciar usuários." }, 403) };
  return { user, profile };
}

async function allowedWorkspaceIds(organizationId: string, ids: unknown) {
  if (!Array.isArray(ids) || !ids.length) return [];
  const requested = ids.filter((id): id is string => typeof id === "string");
  const { data, error } = await admin
    .from("workspaces")
    .select("id")
    .eq("organization_id", organizationId)
    .in("id", requested);
  if (error) throw new Error(error.message);
  return (data ?? []).map((workspace) => workspace.id);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  const auth = await authorize(req);
  if (auth.error) return auth.error;
  const organizationId = auth.profile.organization_id;

  if (req.method === "GET") {
    const { data: profiles, error: profilesError } = await admin
      .from("profiles")
      .select("id,organization_id,full_name,role,created_at,updated_at")
      .eq("organization_id", organizationId)
      .order("full_name");
    if (profilesError) return respond({ error: profilesError.message }, 500);

    const profileIds = (profiles ?? []).map((profile) => profile.id);
    const [{ data: memberships, error: membershipsError }, { data: authUsers }] = await Promise.all([
      profileIds.length
        ? admin.from("workspace_members").select("user_id,workspace_id,can_manage_documents,workspaces(id,name)").in("user_id", profileIds)
        : Promise.resolve({ data: [], error: null }),
      admin.auth.admin.listUsers({ page: 1, perPage: 1000 }),
    ]);
    if (membershipsError) return respond({ error: membershipsError.message }, 500);

    const users = (profiles ?? []).map((profile) => {
      const authUser = authUsers?.users?.find((user) => user.id === profile.id);
      const userMemberships = (memberships ?? []).filter((item) => item.user_id === profile.id);
      return {
        ...profile,
        email: authUser?.email ?? "",
        last_sign_in_at: authUser?.last_sign_in_at ?? null,
        status: authUser?.banned_until ? "inactive" : "active",
        workspaces: userMemberships.map((item) => ({
          id: item.workspace_id,
          name: item.workspaces?.name ?? "",
          can_manage_documents: item.can_manage_documents,
        })),
      };
    });
    return respond({ users });
  }

  const body = await req.json().catch(() => ({}));
  if (!body.full_name) return respond({ error: "Nome completo é obrigatório." }, 400);
  if (body.role && !validRoles.has(body.role)) return respond({ error: "Perfil inválido." }, 400);

  if (req.method === "POST") {
    if (!body.email) return respond({ error: "E-mail é obrigatório." }, 400);
    let workspaceIds: string[];
    try { workspaceIds = await allowedWorkspaceIds(organizationId, body.workspace_ids); } catch (error) { return respond({ error: String(error.message ?? error) }, 400); }

    const { data: invited, error: inviteError } = await admin.auth.admin.inviteUserByEmail(body.email, {
      data: { full_name: body.full_name },
    });
    if (inviteError || !invited.user) return respond({ error: inviteError?.message ?? "Não foi possível enviar o convite." }, 400);

    const { error: profileError } = await admin.from("profiles").upsert({
      id: invited.user.id,
      organization_id: organizationId,
      full_name: body.full_name,
      role: body.role ?? "user",
    });
    if (profileError) return respond({ error: profileError.message }, 500);

    if (workspaceIds.length) {
      const { error } = await admin.from("workspace_members").insert(
        workspaceIds.map((workspaceId) => ({
          workspace_id: workspaceId,
          user_id: invited.user.id,
          can_manage_documents: Boolean(body.can_manage_documents),
        })),
      );
      if (error) return respond({ error: error.message }, 400);
    }
    return respond({ id: invited.user.id, email: invited.user.email, message: "Convite enviado." }, 201);
  }

  if (req.method === "PATCH") {
    if (!body.id) return respond({ error: "Usuário não informado." }, 400);
    const { data: target, error: targetError } = await admin
      .from("profiles")
      .select("id")
      .eq("id", body.id)
      .eq("organization_id", organizationId)
      .maybeSingle();
    if (targetError || !target) return respond({ error: "Usuário não pertence a esta organização." }, 404);

    if (typeof body.active === "boolean") {
      const { error } = await admin.auth.admin.updateUserById(body.id, {
        ban_duration: body.active ? "none" : "876000h",
      });
      if (error) return respond({ error: error.message }, 400);
    }

    const updates: Record<string, unknown> = {};
    if (body.full_name) updates.full_name = body.full_name;
    if (body.role) updates.role = body.role;
    if (Object.keys(updates).length) {
      const { error } = await admin.from("profiles").update(updates).eq("id", body.id).eq("organization_id", organizationId);
      if (error) return respond({ error: error.message }, 400);
    }

    if (Array.isArray(body.workspace_ids)) {
      let workspaceIds: string[];
      try { workspaceIds = await allowedWorkspaceIds(organizationId, body.workspace_ids); } catch (error) { return respond({ error: String(error.message ?? error) }, 400); }
      const { error: removeError } = await admin.from("workspace_members").delete().eq("user_id", body.id);
      if (removeError) return respond({ error: removeError.message }, 400);
      if (workspaceIds.length) {
        const { error } = await admin.from("workspace_members").insert(
          workspaceIds.map((workspaceId) => ({
            workspace_id: workspaceId,
            user_id: body.id,
            can_manage_documents: Boolean(body.can_manage_documents),
          })),
        );
        if (error) return respond({ error: error.message }, 400);
      }
    }
    return respond({ message: "Usuário atualizado." });
  }

  return respond({ error: "Método não suportado." }, 405);
});
