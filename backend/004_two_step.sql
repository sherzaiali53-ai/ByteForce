-- =====================================================================
--  BYTE FORCE - 004_two_step.sql (SQL): two-step verification
--
--  What it is for:
--    If a user turned on the 6-digit authenticator code, their data can only
--    be opened after that code was checked.
--
--  AI assistance: parts of this file were written with the help of an AI assistant
--  (Claude, by Anthropic). Our team reviewed it and can explain it.
-- =====================================================================

-- Two-step verification (authenticator app, TOTP) enforcement. Safe to run twice.
-- When an account has a verified authenticator factor, its data can only be read or
-- changed with a session that passed the code check (JWT claim aal = 'aal2').
-- Accounts without two-step verification work exactly as before.

create or replace function public.byteforce_mfa_ok()
returns boolean language sql stable security definer set search_path = '' as $$
 select coalesce((select auth.jwt()->>'aal'), 'aal1') = 'aal2'
     or not exists (select 1 from auth.mfa_factors f
                    where f.user_id = (select auth.uid()) and f.status = 'verified');
$$;
revoke all on function public.byteforce_mfa_ok() from public, anon;
grant execute on function public.byteforce_mfa_ok() to authenticated;

-- Direct table reads (the app does not use them, but the table grants SELECT) also need it.
drop policy if exists require_two_step on public.byteforce_tracker;
create policy require_two_step on public.byteforce_tracker as restrictive for select to authenticated
 using ((select public.byteforce_mfa_ok()));

do $m$
declare def text; anchor text := ' if p is null or jsonb_typeof(p)<>''object''';
begin
 -- byteforce_action
 def := pg_get_functiondef('public.byteforce_action(jsonb)'::regprocedure);
 if position('byteforce_mfa_ok' in def) = 0 then
  if (length(def) - length(replace(def, anchor, ''))) <> length(anchor) then raise exception 'byteforce_action shape changed; not patched'; end if;
  execute replace(def, anchor, ' if not public.byteforce_mfa_ok() then raise exception ''mfa_required'' using errcode=''42501''; end if;
' || anchor);
 end if;
 -- byteforce_delete_my_account
 def := pg_get_functiondef('public.byteforce_delete_my_account()'::regprocedure);
 if position('byteforce_mfa_ok' in def) = 0 then
  anchor := ' delete from auth.users where id=uid;';
  if (length(def) - length(replace(def, anchor, ''))) <> length(anchor) then raise exception 'byteforce_delete_my_account shape changed; not patched'; end if;
  execute replace(def, anchor, ' if not public.byteforce_mfa_ok() then raise exception ''mfa_required'' using errcode=''42501''; end if;
' || anchor);
 end if;
end $m$;
