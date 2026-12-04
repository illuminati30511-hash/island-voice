alter policy "Members can send own danmaku" on public.danmaku
  with check ((((select auth.uid()) = user_id) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = (select auth.uid())) AND (p.status = 'active'::text)))) AND (member_no = ( SELECT p.member_no
   FROM public.profiles p
  WHERE (p.id = (select auth.uid())))) AND (display_name = ( SELECT p.display_name
   FROM public.profiles p
  WHERE (p.id = (select auth.uid()))))));

alter policy "Members view own invite requests" on public.invite_code_requests
  using ((((select auth.uid()) = user_id) OR public.can_read_management_target(user_id, 'invite.review'::text)));

alter policy "Admins can view invite codes" on public.invite_codes
  using ((public.is_founder() OR (public.has_management_permission('invite.view'::text) AND ((assigned_to IS NULL) OR public.can_read_management_target(assigned_to, 'invite.view'::text)) AND ((created_by IS NULL) OR (created_by = (select auth.uid())) OR public.can_read_management_target(created_by, 'invite.view'::text)))));

alter policy "Users can view own applications" on public.membership_applications
  using (((select auth.uid()) = user_id));

alter policy "Members can view their own profile" on public.profiles
  using (((select auth.uid()) = id));
