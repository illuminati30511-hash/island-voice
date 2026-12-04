create table public.member_support (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  category text not null check (category in ('bug','cooperation','media','feedback','other','appeal')),
  sanction_id uuid references public.member_sanctions(id),
  message text not null check (char_length(btrim(message)) between 1 and 3000),
  response text check (char_length(btrim(response)) between 1 and 3000),
  created_at timestamptz not null default now(),
  closed_at timestamptz,
  check ((category = 'appeal') = (sanction_id is not null)),
  check ((closed_at is null) = (response is null))
);
create unique index member_support_one_appeal on public.member_support (sanction_id) where sanction_id is not null;
create index member_support_mine on public.member_support (user_id,created_at desc);
create index member_support_open on public.member_support (category,created_at) where closed_at is null;

alter table public.member_support enable row level security;
revoke all on public.member_support from public, anon, authenticated;

create function public.submit_member_support(p_category text,p_message text,p_sanction_id uuid default null)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  ticket uuid;
begin
  perform 1 from public.profiles where id=actor for update;
  if not found then raise exception '請先登入會員'; end if;
  if p_category='appeal' then
    if not exists (select 1 from public.get_my_sanctions() s where s.sanction_id=p_sanction_id) then
      raise exception '請選擇自己的處分紀錄';
    end if;
  elsif exists (
    select 1 from public.member_support
    where user_id=actor and category<>'appeal' and created_at>now()-interval '24 hours'
    offset 4
  ) then
    raise exception '已達聯絡上限，請稍後再試';
  end if;
  insert into public.member_support (user_id,category,sanction_id,message)
  values (actor,p_category,p_sanction_id,btrim(p_message))
  returning id into ticket;
  return ticket;
exception when unique_violation then
  raise exception '這筆處分已提出申訴';
end;
$$;

create function public.list_member_support(p_appeals boolean,p_manage boolean default false,p_offset integer default 0)
returns table (
  id uuid, category text, message text, response text, created_at timestamptz, closed_at timestamptz,
  member_no text, sanction_type text, sanction_reason text, sanction_starts_at timestamptz
)
language sql stable security definer set search_path = ''
as $$
  select t.id,t.category,t.message,t.response,t.created_at,t.closed_at,p.member_no::text,
    s.sanction_type,s.reason,s.starts_at
  from public.member_support t
  join public.profiles p on p.id=t.user_id
  left join public.member_sanctions s on s.id=t.sanction_id
  where (t.category='appeal')=p_appeals
    and (
      (not p_manage and t.user_id=(select auth.uid()))
      or (p_manage and public.is_founder() and t.closed_at is null)
    )
  order by
    case when p_manage then t.created_at end asc,
    case when not p_manage then t.created_at end desc,
    t.id
  limit 20 offset greatest(0,least(coalesce(p_offset,0),10000));
$$;

create function public.close_member_support(p_id uuid,p_response text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if not public.is_founder() then raise exception '僅最高管理員可操作'; end if;
  update public.member_support set response=btrim(p_response), closed_at=now()
  where id=p_id and closed_at is null;
  if not found then raise exception '案件已結案或無法取得'; end if;
end;
$$;

revoke all on function public.submit_member_support(text,text,uuid),
  public.list_member_support(boolean,boolean,integer), public.close_member_support(uuid,text)
  from public, anon, authenticated;
grant execute on function public.submit_member_support(text,text,uuid),
  public.list_member_support(boolean,boolean,integer), public.close_member_support(uuid,text)
  to authenticated;
