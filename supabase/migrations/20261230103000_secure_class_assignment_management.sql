create or replace function public.manage_class_assignment(
  p_action text,
  p_class_id uuid,
  p_user_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := (select auth.uid());
  v_role public.app_role;
  v_target_role public.app_role;
  v_class_active boolean;
  v_target_active boolean;
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;
  v_role := app_private.current_role();
  if v_role not in ('system_admin'::public.app_role, 'principal'::public.app_role) then
    raise exception 'Only system administrators or the principal may manage class assignments' using errcode = '42501';
  end if;
  if p_action not in ('assign', 'unassign') then
    raise exception 'Unsupported action' using errcode = '22023';
  end if;
  if p_class_id is null or p_user_id is null then
    raise exception 'Class and staff user are required' using errcode = '22004';
  end if;
  select c.is_active into v_class_active from public.classes c where c.id = p_class_id;
  if coalesce(v_class_active, false) = false then
    raise exception 'Class not found or inactive' using errcode = '23503';
  end if;
  select p.role, p.is_active into v_target_role, v_target_active from public.profiles p where p.id = p_user_id;
  if not found or v_target_active is distinct from true or v_target_role is distinct from 'class_officer'::public.app_role then
    raise exception 'Target must be an active class officer' using errcode = '23514';
  end if;
  if p_action = 'assign' then
    insert into public.class_assignments(class_id, user_id) values (p_class_id, p_user_id)
    on conflict (class_id, user_id) do nothing;
    insert into public.audit_logs(actor_user_id, action, entity_type, entity_id, details)
    values (v_actor, 'class_assignment_created', 'class_assignment', p_class_id::text, jsonb_build_object('class_id', p_class_id, 'user_id', p_user_id));
  else
    delete from public.class_assignments where class_id = p_class_id and user_id = p_user_id;
    if not found then raise exception 'Assignment does not exist' using errcode = 'P0002'; end if;
    insert into public.audit_logs(actor_user_id, action, entity_type, entity_id, details)
    values (v_actor, 'class_assignment_removed', 'class_assignment', p_class_id::text, jsonb_build_object('class_id', p_class_id, 'user_id', p_user_id));
  end if;
  return jsonb_build_object('success', true, 'action', p_action, 'class_id', p_class_id, 'user_id', p_user_id);
end;
$$;
revoke all on function public.manage_class_assignment(text, uuid, uuid) from public, anon;
grant execute on function public.manage_class_assignment(text, uuid, uuid) to authenticated;