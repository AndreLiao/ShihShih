-- ============================================================
-- 拾拾室內設計｜案件進度表 — Supabase 資料庫結構
-- 使用方式：Supabase Dashboard → SQL Editor → 貼上整份 → Run
-- 可重複執行（盡量做到 idempotent），不會刪除既有資料。
-- ============================================================

-- 產生 uuid 需要 pgcrypto（Supabase 預設已啟用，這行只是保險）
create extension if not exists pgcrypto;

-- ------------------------------------------------------------
-- 資料表
-- 階層：projects（案件）→ stages（階段）→ tasks（細項）
--       projects → photos（照片，檔案本體放在 Storage）
-- 角色模型：
--   設計師 = projects.owner_id，可完整讀寫自己的案件；
--   業主   = project_members 裡的 viewer，只能唯讀查看被分享的案件。
-- 業主用自己的帳號登入同一個 App，輸入設計師給的邀請碼加入案件。
-- ------------------------------------------------------------

create table if not exists public.projects (
  id           uuid primary key default gen_random_uuid(),
  owner_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name         text not null,
  type         text not null default 'design-build',  -- design-build | design-only
  status       text,                                  -- null = 自動判斷；pending-measure | in-progress | completed | not-started
  note         text not null default '',
  start_date   date,
  end_date     date,
  measure_date date,
  sort_order   int  not null default 0,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

create table if not exists public.stages (
  id         uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects (id) on delete cascade,
  owner_id   uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name       text not null,
  kind       text not null default 'design',          -- design | construction
  sort_order int  not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.tasks (
  id         uuid primary key default gen_random_uuid(),
  stage_id   uuid not null references public.stages (id) on delete cascade,
  owner_id   uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name       text not null,
  done       boolean not null default false,
  sort_order int  not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.photos (
  id           uuid primary key default gen_random_uuid(),
  project_id   uuid not null references public.projects (id) on delete cascade,
  owner_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  storage_path text not null,   -- Storage 裡的路徑：<owner_id>/<project_id>/<檔名>.jpg
  caption      text not null default '',
  sort_order   int  not null default 0,
  created_at   timestamptz not null default now()
);

-- 業主成員：業主輸入邀請碼後，經 claim_project_invite() 加入。
-- 前端不能直接 INSERT 這張表，只能透過該 RPC，避免自己把自己加進別人的案件。
create table if not exists public.project_members (
  project_id uuid not null references public.projects (id) on delete cascade,
  user_id    uuid not null references auth.users (id) on delete cascade,
  role       text not null default 'viewer' check (role in ('viewer')),
  email      text,
  created_at timestamptz not null default now(),
  primary key (project_id, user_id)
);

-- 邀請碼：每個案件一組有效邀請碼，只存 SHA-256 雜湊（明碼只在產生當下顯示一次）。
-- 重新產生會覆蓋舊雜湊（舊碼立刻失效，已加入的業主不受影響）；刪除此列即撤銷。
create table if not exists public.project_invite_codes (
  project_id uuid primary key references public.projects (id) on delete cascade,
  code_hash  text not null,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 查詢效能索引
create index if not exists projects_owner_idx on public.projects (owner_id, sort_order);
create index if not exists stages_project_idx on public.stages (project_id, sort_order);
create index if not exists stages_owner_idx   on public.stages (owner_id);
create index if not exists tasks_stage_idx    on public.tasks (stage_id, sort_order);
create index if not exists tasks_owner_idx    on public.tasks (owner_id);
create index if not exists photos_project_idx on public.photos (project_id, sort_order);
create index if not exists photos_owner_idx   on public.photos (owner_id);
create index if not exists project_members_user_idx on public.project_members (user_id);
create index if not exists project_invite_codes_hash_idx on public.project_invite_codes (code_hash);

-- ------------------------------------------------------------
-- updated_at 自動更新
-- ------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists projects_set_updated_at on public.projects;
create trigger projects_set_updated_at
  before update on public.projects
  for each row execute function public.set_updated_at();

drop trigger if exists stages_set_updated_at on public.stages;
create trigger stages_set_updated_at
  before update on public.stages
  for each row execute function public.set_updated_at();

drop trigger if exists tasks_set_updated_at on public.tasks;
create trigger tasks_set_updated_at
  before update on public.tasks
  for each row execute function public.set_updated_at();

drop trigger if exists project_invite_codes_set_updated_at on public.project_invite_codes;
create trigger project_invite_codes_set_updated_at
  before update on public.project_invite_codes
  for each row execute function public.set_updated_at();

-- ------------------------------------------------------------
-- 權限判斷輔助函式（security definer，避免 RLS 政策互相遞迴查詢）
-- ------------------------------------------------------------
create or replace function public.is_project_owner(pid uuid)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select pid is not null and exists (
    select 1 from public.projects
    where id = pid and owner_id = auth.uid()
  );
$$;

create or replace function public.can_view_project(pid uuid)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select pid is not null and (
    public.is_project_owner(pid)
    or exists (
      select 1 from public.project_members
      where project_id = pid and user_id = auth.uid()
    )
  );
$$;

create or replace function public.can_view_stage(sid uuid)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select sid is not null and exists (
    select 1 from public.stages
    where id = sid and public.can_view_project(project_id)
  );
$$;

create or replace function public.is_stage_owner(sid uuid)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select sid is not null and exists (
    select 1 from public.stages
    where id = sid and public.is_project_owner(project_id)
  );
$$;

revoke all on function public.is_project_owner(uuid) from public;
revoke all on function public.can_view_project(uuid) from public;
revoke all on function public.can_view_stage(uuid) from public;
revoke all on function public.is_stage_owner(uuid) from public;
grant execute on function public.is_project_owner(uuid) to authenticated;
grant execute on function public.can_view_project(uuid) to authenticated;
grant execute on function public.can_view_stage(uuid) to authenticated;
grant execute on function public.is_stage_owner(uuid) to authenticated;

-- ------------------------------------------------------------
-- RLS（Row Level Security）
-- 設計師（owner）可完整讀寫自己的案件；業主（viewer 成員）只能唯讀
-- 查看被分享的案件。未被邀請的帳號看不到任何案件。
-- 這是 anon 金鑰可以公開放在前端的原因——沒有登入、或沒有權限的
-- 資料，一律被資料庫擋下。
-- ------------------------------------------------------------
alter table public.projects             enable row level security;
alter table public.stages               enable row level security;
alter table public.tasks                enable row level security;
alter table public.photos               enable row level security;
alter table public.project_members      enable row level security;
alter table public.project_invite_codes enable row level security;

-- 資料表基本權限（實際能讀寫哪些列由下方 RLS 政策決定）
grant select, insert, update, delete on public.projects to authenticated;
grant select, insert, update, delete on public.stages to authenticated;
grant select, insert, update, delete on public.tasks to authenticated;
grant select, insert, update, delete on public.photos to authenticated;
grant select, delete on public.project_members to authenticated;
grant select, insert, update, delete on public.project_invite_codes to authenticated;

-- projects：owner 或成員可讀；只有 owner 可寫
drop policy if exists "owner select" on public.projects;
drop policy if exists "view project" on public.projects;
create policy "view project" on public.projects
  for select to authenticated using (public.can_view_project(id));
drop policy if exists "owner insert" on public.projects;
create policy "owner insert" on public.projects
  for insert to authenticated with check (auth.uid() = owner_id);
drop policy if exists "owner update" on public.projects;
create policy "owner update" on public.projects
  for update to authenticated using (auth.uid() = owner_id) with check (auth.uid() = owner_id);
drop policy if exists "owner delete" on public.projects;
create policy "owner delete" on public.projects
  for delete to authenticated using (auth.uid() = owner_id);

-- stages：可查看該案件者可讀；只有案件 owner 可寫
drop policy if exists "owner select" on public.stages;
drop policy if exists "view stages" on public.stages;
create policy "view stages" on public.stages
  for select to authenticated using (public.can_view_project(project_id));
drop policy if exists "owner insert" on public.stages;
create policy "owner insert" on public.stages
  for insert to authenticated
  with check (auth.uid() = owner_id and public.is_project_owner(project_id));
drop policy if exists "owner update" on public.stages;
create policy "owner update" on public.stages
  for update to authenticated
  using (auth.uid() = owner_id and public.is_project_owner(project_id))
  with check (auth.uid() = owner_id and public.is_project_owner(project_id));
drop policy if exists "owner delete" on public.stages;
create policy "owner delete" on public.stages
  for delete to authenticated
  using (auth.uid() = owner_id and public.is_project_owner(project_id));

-- tasks：可查看該案件者可讀；只有案件 owner 可寫
drop policy if exists "owner select" on public.tasks;
drop policy if exists "view tasks" on public.tasks;
create policy "view tasks" on public.tasks
  for select to authenticated using (public.can_view_stage(stage_id));
drop policy if exists "owner insert" on public.tasks;
create policy "owner insert" on public.tasks
  for insert to authenticated
  with check (auth.uid() = owner_id and public.is_stage_owner(stage_id));
drop policy if exists "owner update" on public.tasks;
create policy "owner update" on public.tasks
  for update to authenticated
  using (auth.uid() = owner_id and public.is_stage_owner(stage_id))
  with check (auth.uid() = owner_id and public.is_stage_owner(stage_id));
drop policy if exists "owner delete" on public.tasks;
create policy "owner delete" on public.tasks
  for delete to authenticated
  using (auth.uid() = owner_id and public.is_stage_owner(stage_id));

-- photos：可查看該案件者可讀；只有案件 owner 可寫
drop policy if exists "owner select" on public.photos;
drop policy if exists "view photos" on public.photos;
create policy "view photos" on public.photos
  for select to authenticated using (public.can_view_project(project_id));
drop policy if exists "owner insert" on public.photos;
create policy "owner insert" on public.photos
  for insert to authenticated
  with check (auth.uid() = owner_id and public.is_project_owner(project_id));
drop policy if exists "owner update" on public.photos;
create policy "owner update" on public.photos
  for update to authenticated
  using (auth.uid() = owner_id and public.is_project_owner(project_id))
  with check (auth.uid() = owner_id and public.is_project_owner(project_id));
drop policy if exists "owner delete" on public.photos;
create policy "owner delete" on public.photos
  for delete to authenticated
  using (auth.uid() = owner_id and public.is_project_owner(project_id));

-- project_members：案件 owner 可看全部成員；成員可看自己；
-- 案件 owner 可移除成員，成員可自行離開。沒有 INSERT 政策，
-- 加入只能透過下方 claim_project_invite() RPC。
drop policy if exists "view members" on public.project_members;
create policy "view members" on public.project_members
  for select to authenticated
  using (public.is_project_owner(project_id) or user_id = auth.uid());
drop policy if exists "remove members" on public.project_members;
create policy "remove members" on public.project_members
  for delete to authenticated
  using (public.is_project_owner(project_id) or user_id = auth.uid());

-- project_invite_codes：只有案件 owner 可管理（產生/重新產生/撤銷）
drop policy if exists "owner manage invite codes" on public.project_invite_codes;
create policy "owner manage invite codes" on public.project_invite_codes
  for all to authenticated
  using (public.is_project_owner(project_id))
  with check (public.is_project_owner(project_id));

-- ------------------------------------------------------------
-- 業主加入案件：驗證邀請碼並建立 viewer 成員資格。
-- 邀請碼先正規化（大寫、去除連字號與空白）再以 SHA-256 雜湊比對，
-- 資料庫不保存明碼。失敗一律回傳相同錯誤，不洩漏案件是否存在。
-- 邀請碼為 10 碼（約 49.5 bits 熵），暴力猜測在實務上不可行；
-- 設計師也可隨時重新產生或撤銷邀請碼。
-- ------------------------------------------------------------
create or replace function public.claim_project_invite(p_code text)
returns table (project_id uuid, project_name text)
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  v_normalized text;
  v_hash text;
  v_project_id uuid;
  v_project_name text;
  v_owner_id uuid;
  v_email text;
begin
  if auth.uid() is null then
    raise exception 'invalid invite code';
  end if;
  v_normalized := regexp_replace(upper(coalesce(p_code, '')), '[^A-Z0-9]', '', 'g');
  if length(v_normalized) < 8 then
    raise exception 'invalid invite code';
  end if;
  v_hash := encode(digest(v_normalized, 'sha256'), 'hex');
  select ic.project_id, pr.name, pr.owner_id
    into v_project_id, v_project_name, v_owner_id
  from public.project_invite_codes ic
  join public.projects pr on pr.id = ic.project_id
  where ic.code_hash = v_hash;
  if v_project_id is null then
    raise exception 'invalid invite code';
  end if;
  if v_owner_id <> auth.uid() then
    select email into v_email from auth.users where id = auth.uid();
    if v_email is null then
      v_email := nullif(current_setting('request.jwt.claims', true)::jsonb ->> 'email', '');
    end if;
    insert into public.project_members (project_id, user_id, role, email)
    values (v_project_id, auth.uid(), 'viewer', v_email)
    on conflict (project_id, user_id) do nothing;
  end if;
  return query select v_project_id, v_project_name;
end;
$$;

revoke all on function public.claim_project_invite(text) from public;
revoke all on function public.claim_project_invite(text) from anon;
grant execute on function public.claim_project_invite(text) to authenticated;

-- ------------------------------------------------------------
-- Storage：私有 bucket 存放現場照片。
-- 路徑慣例：<owner_id>/<project_id>/<uuid>.jpg
-- 上傳/修改/刪除限制每位使用者只能操作「以自己 uid 為第一層資料夾」的檔案；
-- 讀取另外允許業主成員讀取被分享案件的照片（見下方政策）。
-- 前端用 signed URL 顯示照片，網址外流也會在期限後失效。
-- ------------------------------------------------------------
insert into storage.buckets (id, name, public)
values ('project-photos', 'project-photos', false)
on conflict (id) do update set public = false;

-- 讀取：設計師讀自己資料夾的照片；業主成員可讀被分享案件的照片
-- （路徑第二層是 project_id，先以正規表示式確認是合法 uuid 再轉型，
--  避免異常路徑造成轉型錯誤）。
drop policy if exists "owner read own photos" on storage.objects;
drop policy if exists "view project photos" on storage.objects;
create policy "view project photos" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'project-photos'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.can_view_project(
        case
          when (storage.foldername(name))[2] ~
            '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
          then (storage.foldername(name))[2]::uuid
          else null
        end
      )
    )
  );

drop policy if exists "owner upload own photos" on storage.objects;
create policy "owner upload own photos" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'project-photos'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "owner update own photos" on storage.objects;
create policy "owner update own photos" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'project-photos'
    and (storage.foldername(name))[1] = auth.uid()::text
  )
  with check (
    bucket_id = 'project-photos'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "owner delete own photos" on storage.objects;
create policy "owner delete own photos" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'project-photos'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- 完成。接著到 Authentication 啟用 Email 登入（註冊需保持開放，
-- 業主要用自己的帳號註冊；未被邀請的帳號看不到任何案件），
-- 再把 Project URL 與 anon key 填進 config.js 即可（見 README.md）。
