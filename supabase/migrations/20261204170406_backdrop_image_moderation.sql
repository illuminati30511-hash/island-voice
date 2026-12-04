create table taiwanbase_internal.backdrop_images (
  id uuid primary key default gen_random_uuid(),
  author_id uuid references public.profiles(id) on delete set null,
  description text not null check (char_length(description) between 1 and 240),
  original_jpeg bytea check (octet_length(original_jpeg) between 4 and 245760),
  public_jpeg bytea check (octet_length(public_jpeg) between 4 and 245760),
  status text not null default 'pending' check (status in ('pending','published','rejected','archived')),
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  check ((status = 'pending') = (original_jpeg is not null)),
  check ((status = 'published') = (public_jpeg is not null))
);
alter table taiwanbase_internal.backdrop_images enable row level security;
revoke all on table taiwanbase_internal.backdrop_images from public, anon, authenticated;
create index backdrop_images_status on taiwanbase_internal.backdrop_images (status, created_at desc);
create index backdrop_images_author on taiwanbase_internal.backdrop_images (author_id, created_at desc);

create function taiwanbase_internal.decode_backdrop_jpeg(p_jpeg text)
returns bytea language plpgsql immutable set search_path = '' as $$
declare pixels bytea;
begin
  if p_jpeg is null or length(p_jpeg) not between 8 and 327680 then
    raise exception '處理後的圖片不得超過 240 KB';
  end if;
  pixels := decode(p_jpeg,'base64');
  if octet_length(pixels) not between 4 and 245760
    or substring(pixels from 1 for 2) <> decode('ffd8','hex')
    or substring(pixels from octet_length(pixels)-1 for 2) <> decode('ffd9','hex') then
    raise exception '只接受處理後的 JPEG 圖片';
  end if;
  return pixels;
end;
$$;
revoke all on function taiwanbase_internal.decode_backdrop_jpeg(text) from public, anon, authenticated;

create function public.submit_backdrop_image(p_description text,p_jpeg text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare actor uuid := auth.uid(); result uuid;
begin
  perform public.assert_full_member(actor);
  if public.has_active_sanction(actor, array['temporary_mute']) then
    raise exception '禁言期間無法投稿圖片';
  end if;
  perform pg_advisory_xact_lock(42570,1);
  if (select count(*) from taiwanbase_internal.backdrop_images where status='pending') >= 100 then
    raise exception '待審圖片已滿，請稍後再試';
  end if;
  if (select count(*) from taiwanbase_internal.backdrop_images where author_id=actor
    and (status='pending' or created_at>now()-interval '1 day')) >= 3 then
    raise exception '每天或同時待審最多三張圖片';
  end if;
  insert into taiwanbase_internal.backdrop_images(author_id,description,original_jpeg)
  values(actor,btrim(p_description),taiwanbase_internal.decode_backdrop_jpeg(p_jpeg))
  returning id into result;
  return result;
end;
$$;

create function public.list_backdrop_images(p_scope text default 'public',p_offset integer default 0)
returns table(id uuid, description text, status text, created_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select b.id,b.description,b.status,b.created_at
  from taiwanbase_internal.backdrop_images b
  where (p_scope='public' and b.status='published')
     or (p_scope='mine' and b.author_id=(select auth.uid()))
     or (p_scope='manage' and public.is_founder() and b.status in ('pending','published'))
  order by (b.status='pending') desc, b.created_at desc, b.id
  limit case when p_scope='public' then 8 else 20 end
  offset case when p_scope='public' then 0 else greatest(0,least(coalesce(p_offset,0),10000)) end;
$$;

create function public.get_backdrop_image(p_id uuid)
returns text language sql stable security definer set search_path = '' as $$
  select encode(case when b.status='published' then b.public_jpeg else b.original_jpeg end,'base64')
  from taiwanbase_internal.backdrop_images b
  where b.id=p_id and (b.status='published'
      or (b.status='pending' and (b.author_id=(select auth.uid()) or public.is_founder())));
$$;

create function public.review_backdrop_image(p_id uuid,p_status text,p_jpeg text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare old_status text;
begin
  if not public.is_founder() then raise exception '僅最高管理員可操作' using errcode='42501'; end if;
  select b.status into old_status from taiwanbase_internal.backdrop_images b where b.id=p_id for update;
  if not found or p_status is null or not ((old_status='pending' and p_status in ('published','rejected'))
       or (old_status='published' and p_status='archived')) then
    raise exception '圖片狀態已變更';
  end if;
  update taiwanbase_internal.backdrop_images
  set status=p_status, original_jpeg=null, reviewed_at=now(),
      public_jpeg=case when p_status='published' then taiwanbase_internal.decode_backdrop_jpeg(p_jpeg) end
  where id=p_id;
  insert into public.admin_audit_logs(admin_id, action, target_type, target_id, old_data, new_data, reason)
  values(auth.uid(),'review_backdrop_image','backdrop_images',p_id::text,
         jsonb_build_object('status',old_status),jsonb_build_object('status',p_status),'圖片審核');
end;
$$;
revoke all on function public.submit_backdrop_image(text,text), public.list_backdrop_images(text,integer),
  public.get_backdrop_image(uuid),public.review_backdrop_image(uuid,text,text) from public,anon,authenticated;
grant execute on function public.list_backdrop_images(text,integer),public.get_backdrop_image(uuid) to anon,authenticated;
grant execute on function public.submit_backdrop_image(text,text),public.review_backdrop_image(uuid,text,text) to authenticated;
