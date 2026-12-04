alter table public.community_content
  drop constraint community_content_kind_check,
  add constraint community_content_kind_check check (kind in ('announcement','proposal','issue','activity'));

create or replace function public.list_community_content(p_kind text, p_manage boolean default false, p_offset integer default 0, p_mine boolean default false)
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
      or (not p_manage and p_mine and x.kind in ('proposal','issue','activity') and x.author_id = (select auth.uid()))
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

create or replace function public.submit_community_content(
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
  elsif p_kind in ('proposal','issue','activity') and author.role in ('L1','L2','L3','L4','L5') then
    perform public.assert_full_member(actor);
    if public.has_active_sanction(actor, array['temporary_mute']) then
      raise exception '禁言期間無法提交內容';
    end if;
    if exists (select 1 from public.community_content
               where author_id=actor and kind=p_kind and status='pending') then
      raise exception '已有同類內容待審核';
    end if;
    insert into public.community_content (kind,title,body,scale,risk,method,source_url)
    values (p_kind,btrim(p_title),btrim(p_body),
      case when p_kind='proposal' then btrim(p_scale) end,
      case when p_kind='proposal' then btrim(p_risk) end,
      case when p_kind='proposal' then btrim(p_method) end,p_source_url)
    returning id into result;
  else
    raise exception '沒有發布權限';
  end if;
  return result;
end;
$$;

create or replace function public.review_community_content(p_id uuid, p_status text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if not public.is_founder() then
    raise exception '僅最高管理員可操作';
  end if;
  update public.community_content set status=p_status
  where id=p_id and (
    (kind in ('proposal','issue','activity') and status='pending' and p_status in ('published','rejected'))
    or (status='published' and p_status='archived')
  );
  if not found then raise exception '內容狀態已變更'; end if;
end;
$$;

create or replace function public.set_community_response(p_id uuid,p_kind text,p_value boolean)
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
    (content_kind in ('announcement','issue','activity') and p_kind='like')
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
