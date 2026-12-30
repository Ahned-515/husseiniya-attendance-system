-- Create in-app notifications when attendance workflow status changes.
-- Parent/guardian delivery is intentionally not included in this migration.
create or replace function public.notify_attendance_workflow_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_title text;
  v_body text;
  v_recipient uuid;
begin
  if new.status is not distinct from old.status then return new; end if;
  if new.status = 'attendance_reviewed' then
    v_title := 'كشف حضور بانتظار اعتماد المدير';
    v_body := 'تمت مراجعة كشف فصل بتاريخ ' || new.attendance_date::text || ' وأصبح بانتظار اعتماد مدير المدرسة.';
    for v_recipient in
      select p.id from public.profiles p
      where p.is_active = true
        and p.role in ('principal'::public.app_role, 'system_admin'::public.app_role)
        and p.id <> coalesce(new.reviewed_by, '00000000-0000-0000-0000-000000000000'::uuid)
    loop
      insert into public.notifications(recipient_user_id, title, body) values (v_recipient, v_title, v_body);
    end loop;
  elsif new.status = 'approved' then
    v_title := 'تم اعتماد كشف الحضور';
    v_body := 'تم اعتماد كشف الفصل بتاريخ ' || new.attendance_date::text || ' بواسطة مدير المدرسة.';
    for v_recipient in
      select p.id from public.profiles p
      where p.is_active = true
        and p.role in ('attendance_officer'::public.app_role, 'class_officer'::public.app_role)
        and p.id <> coalesce(new.approved_by, '00000000-0000-0000-0000-000000000000'::uuid)
        and (p.id = new.submitted_by or p.role = 'attendance_officer'::public.app_role)
    loop
      insert into public.notifications(recipient_user_id, title, body) values (v_recipient, v_title, v_body);
    end loop;
  elsif new.status = 'rejected' then
    v_title := 'كشف الحضور يحتاج إلى تصحيح';
    v_body := 'أُعيد كشف الفصل بتاريخ ' || new.attendance_date::text || ' للتصحيح. السبب: ' || coalesce(nullif(new.notes, ''), 'يرجى مراجعة الكشف.');
    for v_recipient in
      select p.id from public.profiles p
      where p.is_active = true
        and p.role in ('attendance_officer'::public.app_role, 'class_officer'::public.app_role)
        and p.id <> coalesce(new.approved_by, '00000000-0000-0000-0000-000000000000'::uuid)
        and (p.id = new.submitted_by or p.role = 'attendance_officer'::public.app_role)
    loop
      insert into public.notifications(recipient_user_id, title, body) values (v_recipient, v_title, v_body);
    end loop;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_notify_attendance_workflow_change on public.attendance_sessions;
create trigger trg_notify_attendance_workflow_change
after update of status on public.attendance_sessions
for each row
when (old.status is distinct from new.status)
execute function public.notify_attendance_workflow_change();
