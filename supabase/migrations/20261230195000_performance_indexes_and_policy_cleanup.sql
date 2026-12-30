-- Performance indexes and RLS policy consolidation.
-- Applied to the live project before being recorded here; statements are idempotent.

CREATE INDEX IF NOT EXISTS account_requests_reviewed_by_idx ON public.account_requests (reviewed_by);
CREATE INDEX IF NOT EXISTS attendance_record_history_attendance_record_id_idx ON public.attendance_record_history (attendance_record_id);
CREATE INDEX IF NOT EXISTS attendance_record_history_changed_by_idx ON public.attendance_record_history (changed_by);
CREATE INDEX IF NOT EXISTS attendance_records_marked_by_idx ON public.attendance_records (marked_by);
CREATE INDEX IF NOT EXISTS attendance_records_student_id_idx ON public.attendance_records (student_id);
CREATE INDEX IF NOT EXISTS attendance_sessions_approved_by_idx ON public.attendance_sessions (approved_by);
CREATE INDEX IF NOT EXISTS attendance_sessions_reviewed_by_idx ON public.attendance_sessions (reviewed_by);
CREATE INDEX IF NOT EXISTS attendance_sessions_submitted_by_idx ON public.attendance_sessions (submitted_by);
CREATE INDEX IF NOT EXISTS audit_logs_actor_user_id_idx ON public.audit_logs (actor_user_id);
CREATE INDEX IF NOT EXISTS class_assignments_user_id_idx ON public.class_assignments (user_id);
CREATE INDEX IF NOT EXISTS notifications_recipient_user_id_idx ON public.notifications (recipient_user_id);
CREATE INDEX IF NOT EXISTS notifications_student_id_idx ON public.notifications (student_id);
CREATE INDEX IF NOT EXISTS parent_student_links_student_id_idx ON public.parent_student_links (student_id);
CREATE INDEX IF NOT EXISTS parent_student_links_verified_by_idx ON public.parent_student_links (verified_by);
CREATE INDEX IF NOT EXISTS students_class_id_idx ON public.students (class_id);

DROP POLICY IF EXISTS profiles_select_own_profile ON public.profiles;

DROP POLICY IF EXISTS guardian_contacts_write_admin ON public.student_guardian_contacts;
CREATE POLICY guardian_contacts_insert_admin
ON public.student_guardian_contacts
FOR INSERT TO authenticated
WITH CHECK (app_private.is_admin_or_principal());

CREATE POLICY guardian_contacts_update_admin
ON public.student_guardian_contacts
FOR UPDATE TO authenticated
USING (app_private.is_admin_or_principal())
WITH CHECK (app_private.is_admin_or_principal());

CREATE POLICY guardian_contacts_delete_admin
ON public.student_guardian_contacts
FOR DELETE TO authenticated
USING (app_private.is_admin_or_principal());
