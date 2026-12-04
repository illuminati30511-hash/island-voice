create table public.community_content (
  id uuid primary key default gen_random_uuid(),
  author_id uuid references public.profiles(id) on delete set null default auth.uid(),
  kind text not null check (kind in ('announcement', 'proposal')),
  title text not null check (char_length(btrim(title)) between 1 and 120),
  body text not null check (char_length(btrim(body)) between 1 and 5000),
  scale text,
  risk text,
  method text,
  source_url text check (source_url ~ '^https://[^[:space:]]+$' and char_length(source_url) <= 1000),
  priority smallint not null default 0 check (priority between 0 and 2),
  status text not null default 'pending' check (status in ('pending','published','rejected','archived')),
  created_at timestamptz not null default now(),
  starts_at timestamptz not null default now(),
  ends_at timestamptz,
  check (ends_at is null or ends_at > starts_at),
  check (kind <> 'proposal' or (
    scale is not null and char_length(btrim(scale)) between 1 and 1000
    and risk is not null and char_length(btrim(risk)) between 1 and 1000
    and method is not null and char_length(btrim(method)) between 1 and 3000
  ))
);

create table public.community_responses (
  content_id uuid not null references public.community_content(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  kind text not null check (kind in ('like','feasibility','participation')),
  value boolean not null,
  primary key (content_id,user_id,kind)
);

alter table public.community_content enable row level security;
alter table public.community_responses enable row level security;
revoke all on public.community_content, public.community_responses from public, anon, authenticated;
create index community_content_listing on public.community_content (kind,status,created_at desc);
create index community_responses_totals on public.community_responses (content_id,kind,value);

-- Public reads expose only the fields shown on the site. Keep author IDs and individual votes private.
create function public.list_community_content(p_kind text, p_manage boolean default false, p_offset integer default 0, p_mine boolean default false)
returns table (
  id uuid, title text, body text, scale text, risk text, method text, source_url text,
  priority smallint, status text, starts_at timestamptz, ends_at timestamptz,
  likes bigint, feasible bigint, infeasible bigint, participating bigint, not_participating bigint,
  my_like boolean, my_feasibility boolean, my_participation boolean
)
language sql stable security definer set search_path = ''
as $$
  select c.id,c.title,c.body,c.scale,c.risk,c.method,c.source_url,
    c.priority,c.status,c.starts_at,c.ends_at,
    coalesce(v.likes,0),coalesce(v.feasible,0),coalesce(v.infeasible,0),
    coalesce(v.participating,0),coalesce(v.not_participating,0),
    v.my_like,v.my_feasibility,v.my_participation
  from (
    select * from public.community_content x
    where x.kind = p_kind and (
      (not p_manage and not p_mine and x.status = 'published' and x.starts_at <= now() and (x.ends_at is null or x.ends_at > now()))
      or (p_manage and public.is_founder())
      or (not p_manage and p_mine and x.kind = 'proposal' and x.author_id = (select auth.uid()))
    )
    order by (x.status = 'pending') desc, x.priority desc, x.created_at desc, x.id desc
    limit 20 offset greatest(0,least(coalesce(p_offset,0),10000))
  ) c
  left join lateral (
    select count(*) filter (where r.kind='like' and r.value) likes,
      count(*) filter (where r.kind='feasibility' and r.value) feasible,
      count(*) filter (where r.kind='feasibility' and not r.value) infeasible,
      count(*) filter (where r.kind='participation' and r.value) participating,
      count(*) filter (where r.kind='participation' and not r.value) not_participating,
      bool_or(r.value) filter (where r.kind='like' and r.user_id=(select auth.uid())) my_like,
      bool_or(r.value) filter (where r.kind='feasibility' and r.user_id=(select auth.uid())) my_feasibility,
      bool_or(r.value) filter (where r.kind='participation' and r.user_id=(select auth.uid())) my_participation
    from public.community_responses r where r.content_id=c.id
  ) v on true
  order by (c.status = 'pending') desc, c.priority desc, c.created_at desc, c.id desc;
$$;

create function public.submit_community_content(
  p_kind text, p_title text, p_body text, p_scale text default null, p_risk text default null,
  p_method text default null, p_source_url text default null, p_priority smallint default 0,
  p_starts_at timestamptz default null, p_ends_at timestamptz default null
) returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  author public.profiles%rowtype;
  result uuid;
begin
  select * into author from public.profiles where id=actor for update;
  if not found or author.status is distinct from 'active' then
    raise exception '請登入已啟用會員';
  end if;
  if p_kind = 'announcement' and public.is_founder() then
    insert into public.community_content (kind,title,body,source_url,priority,status,starts_at,ends_at)
    values (p_kind,btrim(p_title),btrim(p_body),p_source_url,p_priority,'published',coalesce(p_starts_at,now()),p_ends_at)
    returning id into result;
  elsif p_kind = 'proposal' and author.role in ('L1','L2','L3','L4','L5') then
    perform public.assert_full_member(actor);
    if public.has_active_sanction(actor, array['temporary_mute']) then
      raise exception '禁言期間無法提交提案';
    end if;
    if exists (select 1 from public.community_content
               where author_id=actor and kind='proposal' and status='pending') then
      raise exception '已有提案待審核';
    end if;
    insert into public.community_content (kind,title,body,scale,risk,method,source_url)
    values (p_kind,btrim(p_title),btrim(p_body),btrim(p_scale),btrim(p_risk),btrim(p_method),p_source_url)
    returning id into result;
  else
    raise exception '沒有發布權限';
  end if;
  return result;
end;
$$;

create function public.review_community_content(p_id uuid, p_status text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if not public.is_founder() then
    raise exception '僅最高管理員可操作';
  end if;
  update public.community_content set status=p_status
  where id=p_id and (
    (kind='proposal' and status='pending' and p_status in ('published','rejected'))
    or (status='published' and p_status='archived')
  );
  if not found then raise exception '內容狀態已變更'; end if;
end;
$$;

create function public.set_community_response(p_id uuid,p_kind text,p_value boolean)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  content_kind text;
begin
  perform public.assert_full_member(actor);
  select kind into content_kind from public.community_content where id=p_id and status='published'
    and starts_at<=now() and (ends_at is null or ends_at>now()) for share;
  if not found or p_kind is null or not (
    (content_kind='announcement' and p_kind='like')
    or (content_kind='proposal' and p_kind in ('feasibility','participation'))
  ) then raise exception '此內容目前無法互動'; end if;
  if p_value is null then
    delete from public.community_responses where content_id=p_id and user_id=actor and kind=p_kind;
  else
    insert into public.community_responses (content_id,user_id,kind,value) values (p_id,actor,p_kind,p_value)
    on conflict (content_id,user_id,kind) do update set value=excluded.value;
  end if;
end;
$$;

revoke all on function public.list_community_content(text,boolean,integer,boolean),
  public.submit_community_content(text,text,text,text,text,text,text,smallint,timestamptz,timestamptz),
  public.review_community_content(uuid,text), public.set_community_response(uuid,text,boolean)
  from public,anon,authenticated;
grant execute on function public.list_community_content(text,boolean,integer,boolean) to anon,authenticated;
grant execute on function public.submit_community_content(text,text,text,text,text,text,text,smallint,timestamptz,timestamptz),
  public.review_community_content(uuid,text),public.set_community_response(uuid,text,boolean) to authenticated;
