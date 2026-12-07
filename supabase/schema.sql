-- LLM Corporativa — base inicial de autorização multi-organização.
-- Execute como migration no Supabase e revise nomes/limites antes de produção.

create extension if not exists pgcrypto;
create schema if not exists private;

create type public.app_role as enum ('admin', 'manager', 'user');
create type public.document_status as enum ('pending', 'processing', 'available', 'error', 'archived');

create table if not exists public.organizations (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  organization_id uuid not null references public.organizations(id) on delete restrict,
  full_name text not null,
  role public.app_role not null default 'user',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.workspaces (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  name text not null,
  description text,
  created_at timestamptz not null default now(),
  unique (organization_id, name)
);

create table if not exists public.workspace_members (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  can_manage_documents boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (workspace_id, user_id)
);

create table if not exists public.documents (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  workspace_id uuid not null references public.workspaces(id) on delete restrict,
  name text not null,
  storage_path text not null,
  mime_type text not null check (mime_type in ('application/pdf', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'text/plain')),
  size_bytes bigint not null check (size_bytes > 0),
  category text,
  sector text,
  status public.document_status not null default 'pending',
  uploaded_by uuid not null references public.profiles(id) on delete restrict,
  updated_by uuid references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create table if not exists public.document_events (
  id uuid primary key default gen_random_uuid(),
  document_id uuid not null references public.documents(id) on delete cascade,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  actor_id uuid not null references public.profiles(id) on delete restrict,
  action text not null check (action in ('uploaded', 'updated', 'reprocessed', 'archived', 'restored')),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  workspace_id uuid not null references public.workspaces(id) on delete restrict,
  user_id uuid not null references public.profiles(id) on delete cascade,
  title text not null default 'Nova conversa',
  created_at timestamptz not null default now()
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  role text not null check (role in ('user', 'assistant')),
  content text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.retrieved_sources (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null references public.messages(id) on delete cascade,
  document_id uuid references public.documents(id) on delete set null,
  document_name text,
  excerpt text,
  page_label text,
  created_at timestamptz not null default now()
);

create table if not exists public.admin_audit_log (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  actor_id uuid not null references public.profiles(id) on delete restrict,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists profiles_organization_id_idx on public.profiles (organization_id);
create index if not exists workspaces_organization_id_idx on public.workspaces (organization_id);
create index if not exists workspace_members_user_id_idx on public.workspace_members (user_id);
create index if not exists documents_organization_id_idx on public.documents (organization_id);
create index if not exists documents_workspace_id_idx on public.documents (workspace_id);
create index if not exists documents_uploaded_by_idx on public.documents (uploaded_by);
create index if not exists documents_updated_by_idx on public.documents (updated_by);
create index if not exists document_events_document_id_idx on public.document_events (document_id);
create index if not exists document_events_organization_id_idx on public.document_events (organization_id);
create index if not exists document_events_actor_id_idx on public.document_events (actor_id);
create index if not exists conversations_organization_id_idx on public.conversations (organization_id);
create index if not exists conversations_workspace_id_idx on public.conversations (workspace_id);
create index if not exists conversations_user_id_idx on public.conversations (user_id);
create index if not exists messages_conversation_id_idx on public.messages (conversation_id);
create index if not exists retrieved_sources_message_id_idx on public.retrieved_sources (message_id);
create index if not exists retrieved_sources_document_id_idx on public.retrieved_sources (document_id);
create index if not exists admin_audit_log_organization_id_idx on public.admin_audit_log (organization_id);
create index if not exists admin_audit_log_actor_id_idx on public.admin_audit_log (actor_id);

create or replace function private.current_profile()
returns public.profiles
language sql
stable
security definer
set search_path = public
as $$ select p from public.profiles p where p.id = (select auth.uid()) limit 1 $$;

create or replace function private.is_workspace_member(target_workspace uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = target_workspace and wm.user_id = (select auth.uid())
  )
  or exists (
    select 1 from public.workspaces w
    join public.profiles p on p.organization_id = w.organization_id
    where w.id = target_workspace and p.id = (select auth.uid()) and p.role = 'admin'
  );
$$;

revoke all on function private.current_profile() from public;
revoke all on function private.is_workspace_member(uuid) from public;
grant execute on function private.current_profile() to authenticated;
grant execute on function private.is_workspace_member(uuid) to authenticated;

alter table public.organizations enable row level security;
alter table public.profiles enable row level security;
alter table public.workspaces enable row level security;
alter table public.workspace_members enable row level security;
alter table public.documents enable row level security;
alter table public.document_events enable row level security;
alter table public.conversations enable row level security;
alter table public.messages enable row level security;
alter table public.retrieved_sources enable row level security;
alter table public.admin_audit_log enable row level security;

create policy "organizations read own organization" on public.organizations for select to authenticated
  using (id = (select (private.current_profile()).organization_id));

-- O catálogo público contém apenas o nome da organização e das áreas.
-- Documentos, perfis, conversas e auditoria continuam protegidos por RLS.
create policy "public read workspace catalog" on public.organizations for select to anon
  using (name = 'LLM Corporativa — Thiago');

create policy "profiles read own organization" on public.profiles for select to authenticated
  using (organization_id = (select (private.current_profile()).organization_id));

create policy "workspace members read authorized workspaces" on public.workspaces for select to authenticated
  using (private.is_workspace_member(id));

create policy "public read public workspaces" on public.workspaces for select to anon
  using (exists (select 1 from public.organizations o where o.id = organization_id and o.name = 'LLM Corporativa — Thiago'));

create policy "members read authorized memberships" on public.workspace_members for select to authenticated
  using (user_id = (select auth.uid()) or private.is_workspace_member(workspace_id));

create policy "members read authorized documents" on public.documents for select to authenticated
  using (private.is_workspace_member(workspace_id) and deleted_at is null);

create policy "managers create documents" on public.documents for insert to authenticated
  with check (
    private.is_workspace_member(workspace_id)
    and exists (select 1 from public.workspace_members wm where wm.workspace_id = documents.workspace_id and wm.user_id = (select auth.uid()) and wm.can_manage_documents)
  );

create policy "managers update documents" on public.documents for update to authenticated
  using (private.is_workspace_member(workspace_id))
  with check (private.is_workspace_member(workspace_id));

create policy "members read document events" on public.document_events for select to authenticated
  using (private.is_workspace_member((select d.workspace_id from public.documents d where d.id = document_id)));

create policy "users read own conversations" on public.conversations for select to authenticated
  using (user_id = (select auth.uid()) and private.is_workspace_member(workspace_id));

create policy "users create own conversations" on public.conversations for insert to authenticated
  with check (user_id = (select auth.uid()) and private.is_workspace_member(workspace_id));

create policy "users read messages in own conversations" on public.messages for select to authenticated
  using (exists (select 1 from public.conversations c where c.id = conversation_id and c.user_id = (select auth.uid())));

create policy "users write messages in own conversations" on public.messages for insert to authenticated
  with check (exists (select 1 from public.conversations c where c.id = conversation_id and c.user_id = (select auth.uid())));

create policy "users read sources in own messages" on public.retrieved_sources for select to authenticated
  using (exists (select 1 from public.messages m join public.conversations c on c.id = m.conversation_id where m.id = message_id and c.user_id = (select auth.uid())));

create policy "admins read audit log" on public.admin_audit_log for select to authenticated
  using (
    organization_id = (select (private.current_profile()).organization_id)
    and (select (private.current_profile()).role) = 'admin'
  );

-- O bucket de documentos deve ser privado e ter políticas em storage.objects
-- que validem o workspace extraído do caminho e a função is_workspace_member.
