-- =====================================================================
--  BYTE FORCE - 001_phone_accounts.sql (SQL): the online database
--
--  What it is for:
--    - Creates the table byteforce_tracker: one row per user with their data.
--    - Row Level Security: each user can read and change ONLY their own row.
--    - byteforce_action(): the only way the apps change data, with checks.
--
--  AI assistance: parts of this file were written with the help of an AI assistant
--  (Claude, by Anthropic). Our team reviewed it and can explain it.
-- =====================================================================

-- Byte Force phone-only backend. No Mac data is uploaded.
create table public.byteforce_tracker (
 user_id uuid primary key references auth.users(id) on delete cascade,
 data jsonb not null default '{"expenses":[],"budgets":{},"closed":[],"customCategories":[]}'::jsonb,
 version bigint not null default 0,
 updated_at timestamptz not null default now(),
 constraint byteforce_data_object check (jsonb_typeof(data) = 'object')
);
alter table public.byteforce_tracker enable row level security;
revoke all on public.byteforce_tracker from anon, authenticated;
grant select on public.byteforce_tracker to authenticated;
create policy owner_reads_tracker on public.byteforce_tracker for select to authenticated using (user_id = (select auth.uid()));

create function public.byteforce_action(p jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
 uid uuid := auth.uid(); d jsonb; v bigint; a text := coalesce(p->>'action','state');
 i integer; c integer; m text; dt date; amount bigint; nm text; em text;
 sum_spend bigint; entry jsonb; record jsonb; found boolean;
begin
 if uid is null or not exists(select 1 from auth.users u where u.id=uid and u.email_confirmed_at is not null and u.deleted_at is null) then
  raise exception 'A verified account is required' using errcode='42501';
 end if;
 if p is null or jsonb_typeof(p)<>'object' or octet_length(p::text)>12000 then raise exception 'Invalid request'; end if;
 insert into public.byteforce_tracker(user_id) values(uid) on conflict(user_id) do nothing;
 select data, version into d,v from public.byteforce_tracker where user_id=uid for update;
 if a <> 'state' and (p->>'version' is null or (p->>'version')::bigint <> v) then
  raise exception 'Data changed on another phone. Refresh before saving.' using errcode='40001';
 end if;
 c:=jsonb_array_length(d->'customCategories')+6;
 if a='expense' then
  if coalesce(p->>'amount','') !~ '^[0-9]{1,10}$' then raise exception 'Invalid amount'; end if;
  amount:=(p->>'amount')::bigint;
  if amount<1 or amount>1000000000 then raise exception 'Amount out of range'; end if;
  i:=(p->>'category')::integer-1;
  if i is null or i<0 or i>=c then raise exception 'Invalid category'; end if;
  if i>=6 and ((p->>'category_name') is distinct from (d->'customCategories'->(i-6)->>'name') or (p->>'category_emoji') is distinct from (d->'customCategories'->(i-6)->>'emoji')) then raise exception 'Category changed. Refresh first.'; end if;
  if coalesce(p->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid date'; end if;
  dt:=(p->>'date')::date;
  if dt<'1900-01-01'::date or dt>current_date+1 then raise exception 'Date out of range'; end if;
  m:=left(p->>'date',7);
  if (d->'closed') ? m then raise exception 'Month is closed'; end if;
  if length(coalesce(p->>'note',''))>120 or coalesce(p->>'note','') ~ '[\r\n]' then raise exception 'Invalid note'; end if;
  if jsonb_array_length(d->'expenses')>=10000 then raise exception 'Record limit reached'; end if;
  entry:=jsonb_build_object('amount',amount,'category',i,'date',p->>'date','note',coalesce(p->>'note',''));
  d:=jsonb_set(d,'{expenses}',(d->'expenses')||jsonb_build_array(entry));
 elsif a='category' then
  nm:=btrim(p->>'name');em:=p->>'emoji';
  if nm is null or length(nm)<1 or length(nm)>30 or nm ~ '[[:cntrl:]]' or em is null or length(em)<1 or octet_length(em)>40 or em ~ '[[:cntrl:]]' or c>=36 then raise exception 'Invalid category or limit reached'; end if;
  if exists(select 1 from jsonb_array_elements(d->'customCategories') x where lower(x->>'name')=lower(nm)) then raise exception 'Category name already exists'; end if;
  d:=jsonb_set(d,'{customCategories}',(d->'customCategories')||jsonb_build_array(jsonb_build_object('name',nm,'emoji',em)));
 elsif a='delete_category' then
  i:=(p->>'category')::integer-1;
  if i is null or i<6 or i>=c then raise exception 'Default categories cannot be deleted'; end if;
  if (p->>'name') is distinct from (d->'customCategories'->(i-6)->>'name') or (p->>'emoji') is distinct from (d->'customCategories'->(i-6)->>'emoji') then raise exception 'Category changed. Refresh first.'; end if;
  d:=jsonb_set(d,'{customCategories}',(d->'customCategories')-(i-6));
  select coalesce(jsonb_agg(case when (e->>'category')::integer=i then jsonb_set(e,'{category}','5'::jsonb) when (e->>'category')::integer>i then jsonb_set(e,'{category}',to_jsonb((e->>'category')::integer-1)) else e end order by ord),'[]'::jsonb)
  into entry from jsonb_array_elements(d->'expenses') with ordinality as x(e,ord);
  d:=jsonb_set(d,'{expenses}',entry);
 elsif a='budget' then
  m:=p->>'month';
  if m is null or m !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' or left(m,4)::integer<1900 then raise exception 'Invalid month'; end if;
  if (d->'closed') ? m then raise exception 'Month is closed'; end if;
  if coalesce(p->>'amount','') !~ '^[0-9]{1,13}$' then raise exception 'Invalid budget'; end if;
  amount:=(p->>'amount')::bigint;if amount<1 or amount>1000000000000 then raise exception 'Budget out of range'; end if;
  d:=jsonb_set(d,array['budgets',m],to_jsonb(amount),true);
 elsif a='reward' then
  m:=p->>'month';
  if m is null or m !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' or m>=to_char(current_date,'YYYY-MM') or (d->'closed') ? m or not (d->'budgets') ? m then raise exception 'Month not eligible'; end if;
  select coalesce(sum((e->>'amount')::bigint),0),count(*)>0 into sum_spend,found from jsonb_array_elements(d->'expenses') e where left(e->>'date',7)=m;
  if not found or sum_spend >= (d->'budgets'->>m)::bigint then raise exception 'Month not eligible'; end if;
  d:=jsonb_set(d,'{closed}',(d->'closed')||jsonb_build_array(m));
 elsif a<>'state' then raise exception 'Unknown action';
 end if;
 if a<>'state' then v:=v+1;update public.byteforce_tracker set data=d,version=v,updated_at=now() where user_id=uid;end if;
 return d || jsonb_build_object('today',to_char(current_date,'YYYY-MM-DD'),'xp',jsonb_array_length(d->'closed')*100,'version',v);
end $$;
revoke all on function public.byteforce_action(jsonb) from public,anon;
grant execute on function public.byteforce_action(jsonb) to authenticated;

-- Used only after the person explicitly confirms account deletion in the app.
create function public.byteforce_delete_my_account()
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid:=auth.uid();
begin
 if uid is null then raise exception 'Authentication required' using errcode='42501'; end if;
 delete from auth.users where id=uid;
end $$;
revoke all on function public.byteforce_delete_my_account() from public,anon;
grant execute on function public.byteforce_delete_my_account() to authenticated;
