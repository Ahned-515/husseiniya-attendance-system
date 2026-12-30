-- Secure attendance workflow RPC; deployed as Supabase migration.
-- All writes are transactional and role-checked inside SECURITY DEFINER.
create or replace function public.manage_attendance_session(
  p_action text,p_class_id uuid,p_attendance_date date,p_records jsonb default '[]'::jsonb,p_notes text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid(); v_role text := app_private.current_role();
  v_session public.attendance_sessions%rowtype; v_expected integer; v_received integer;
  v_item jsonb; v_student uuid; v_status public.attendance_status; v_old public.attendance_status;
begin
  if v_uid is null or v_role is null then raise exception 'غير مصرح: يلزم تسجيل الدخول بحساب إداري نشط'; end if;
  if p_action in ('save','submit') then
    if v_role not in ('system_admin','principal','attendance_officer','class_officer') then raise exception 'ليس لديك صلاحية تسجيل الحضور'; end if;
    if p_class_id is null or p_attendance_date is null then raise exception 'يجب تحديد الفصل والتاريخ'; end if;
    if v_role='class_officer' and not exists(select 1 from public.class_assignments ca where ca.class_id=p_class_id and ca.user_id=v_uid) then raise exception 'الفصل غير مخصص لحسابك'; end if;
    if not exists(select 1 from public.classes c where c.id=p_class_id and c.is_active) then raise exception 'الفصل غير موجود أو غير نشط'; end if;
    if jsonb_typeof(coalesce(p_records,'[]'::jsonb))<>'array' then raise exception 'صيغة كشف الحضور غير صحيحة'; end if;
    select count(*) into v_expected from public.students s where s.class_id=p_class_id and s.is_active;
    select count(*) into v_received from jsonb_array_elements(coalesce(p_records,'[]'::jsonb));
    if v_expected=0 or v_received<>v_expected then raise exception 'يجب استكمال حالة جميع الطلاب النشطين قبل الحفظ'; end if;
    if exists(select 1 from jsonb_array_elements(p_records) as x(value) where not (x.value ? 'student_id') or not (x.value ? 'status')) then raise exception 'هناك سجل طالب ناقص'; end if;
    if exists(select 1 from jsonb_array_elements(p_records) as x(value) where (x.value->>'status') not in ('present','absent','late','excused')) then raise exception 'حالة حضور غير معروفة'; end if;
    if exists(select 1 from jsonb_array_elements(p_records) as x(value) left join public.students s on s.id=(x.value->>'student_id')::uuid where s.id is null or s.class_id<>p_class_id or not s.is_active) then raise exception 'الكشف يحتوي طالبًا خارج الفصل أو غير نشط'; end if;
    if (select count(distinct x.value->>'student_id') from jsonb_array_elements(p_records) as x(value))<>v_received then raise exception 'يوجد طالب مكرر في الكشف'; end if;
    select * into v_session from public.attendance_sessions where class_id=p_class_id and attendance_date=p_attendance_date for update;
    if found and v_session.status not in ('draft','rejected') then raise exception 'هذا الكشف تم إرساله بالفعل ولا يمكن تعديله'; end if;
    if found then
      update public.attendance_sessions set status=case when p_action='submit' then 'submitted'::public.session_status else 'draft'::public.session_status end,
        submitted_by=case when p_action='submit' then v_uid else null end,submitted_at=case when p_action='submit' then now() else null end,
        notes=p_notes,updated_at=now() where id=v_session.id returning * into v_session;
    else
      insert into public.attendance_sessions(class_id,attendance_date,status,submitted_by,submitted_at,notes)
      values(p_class_id,p_attendance_date,case when p_action='submit' then 'submitted'::public.session_status else 'draft'::public.session_status end,
        case when p_action='submit' then v_uid else null end,case when p_action='submit' then now() else null end,p_notes) returning * into v_session;
    end if;
    for v_item in select value from jsonb_array_elements(p_records) loop
      v_student:=(v_item->>'student_id')::uuid;v_status:=(v_item->>'status')::public.attendance_status;
      select ar.status into v_old from public.attendance_records ar where ar.session_id=v_session.id and ar.student_id=v_student;
      if found and v_old is distinct from v_status then
        insert into public.attendance_record_history(attendance_record_id,old_status,new_status,changed_by,reason)
        select ar.id,v_old,v_status,v_uid,coalesce(nullif(v_item->>'note',''),'تحديث كشف الحضور') from public.attendance_records ar where ar.session_id=v_session.id and ar.student_id=v_student;
      end if;
      insert into public.attendance_records(session_id,student_id,status,note,marked_by) values(v_session.id,v_student,v_status,nullif(v_item->>'note',''),v_uid)
      on conflict(session_id,student_id) do update set status=excluded.status,note=excluded.note,marked_by=excluded.marked_by,marked_at=now();
    end loop;
    insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,details)
    values(v_uid,'attendance_'||p_action,'attendance_session',v_session.id::text,jsonb_build_object('class_id',p_class_id,'attendance_date',p_attendance_date,'records',v_received));
    return jsonb_build_object('ok',true,'session_id',v_session.id,'status',v_session.status,'records',v_received);
  elsif p_action='review' then
    if v_role not in ('attendance_officer','system_admin') then raise exception 'مراجعة الكشف متاحة لمسؤول الغياب أو مدير النظام فقط'; end if;
    update public.attendance_sessions set status='attendance_reviewed',reviewed_by=v_uid,reviewed_at=now(),updated_at=now()
    where class_id=p_class_id and attendance_date=p_attendance_date and status='submitted' returning * into v_session;
  elsif p_action in ('approve','reject') then
    if v_role not in ('principal','system_admin') then raise exception 'اعتماد الكشف أو إعادته للتصحيح متاح لمدير المدرسة أو مدير النظام فقط'; end if;
    if p_action='approve' then
      update public.attendance_sessions set status='approved',approved_by=v_uid,approved_at=now(),updated_at=now()
      where class_id=p_class_id and attendance_date=p_attendance_date and status='attendance_reviewed' returning * into v_session;
    else
      update public.attendance_sessions set status='rejected',notes=coalesce(nullif(p_notes,''),'أعيد الكشف للتصحيح'),updated_at=now()
      where class_id=p_class_id and attendance_date=p_attendance_date and status in ('submitted','attendance_reviewed') returning * into v_session;
    end if;
  else raise exception 'إجراء غير معروف';
  end if;
  if v_session.id is null then raise exception 'لم يتم العثور على كشف بالحالة المطلوبة'; end if;
  insert into public.audit_logs(actor_user_id,action,entity_type,entity_id,details)
  values(v_uid,'attendance_'||p_action,'attendance_session',v_session.id::text,jsonb_build_object('class_id',p_class_id,'attendance_date',p_attendance_date,'notes',p_notes));
  return jsonb_build_object('ok',true,'session_id',v_session.id,'status',v_session.status);
end; $$;
revoke all on function public.manage_attendance_session(text,uuid,date,jsonb,text) from public,anon;
grant execute on function public.manage_attendance_session(text,uuid,date,jsonb,text) to authenticated;
