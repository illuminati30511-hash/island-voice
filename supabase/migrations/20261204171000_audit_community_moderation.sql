create function taiwanbase_internal.audit_community_moderation()
returns trigger language plpgsql set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  audit_action text;
  previous_state jsonb;
  next_state jsonb;
begin
  if actor is null then return new; end if;
  if public.is_founder() is distinct from true then
    raise exception '僅最高管理員可操作' using errcode = '42501';
  end if;

  if TG_TABLE_NAME = 'community_content' then
    if TG_OP = 'INSERT' then
      audit_action := 'publish_community_announcement';
    else
      audit_action := 'review_community_content';
      previous_state := jsonb_build_object('status',old.status);
    end if;
    next_state := jsonb_build_object('kind',new.kind,'status',new.status);
  else
    audit_action := 'close_member_support';
    previous_state := jsonb_build_object('closed',false);
    next_state := jsonb_build_object('category',new.category,'closed',true);
  end if;

  insert into public.admin_audit_logs (admin_id,action,target_type,target_id,old_data,new_data,reason)
  values (actor,audit_action,TG_TABLE_NAME,new.id::text,previous_state,next_state,'管理員操作');
  return new;
end;
$$;

revoke all on function taiwanbase_internal.audit_community_moderation() from public, anon, authenticated;

create trigger audit_community_announcement
after insert on public.community_content
for each row when (new.kind = 'announcement' and new.status = 'published')
execute function taiwanbase_internal.audit_community_moderation();

create trigger audit_community_review
after update of status on public.community_content
for each row when (old.status is distinct from new.status)
execute function taiwanbase_internal.audit_community_moderation();

create trigger audit_member_support_close
after update of closed_at on public.member_support
for each row when (old.closed_at is null and new.closed_at is not null)
execute function taiwanbase_internal.audit_community_moderation();
