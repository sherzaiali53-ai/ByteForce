-- =====================================================================
--  BYTE FORCE - 003_offline_sync.sql (SQL): offline changes without duplicates
--
--  What it is for:
--    Every offline change has a unique id. If the phone sends it twice
--    (bad internet), the database saves it only once.
--
--  AI assistance: parts of this file were written with the help of an AI assistant
--  (Claude, by Anthropic). Our team reviewed it and can explain it.
-- =====================================================================

-- Offline sync support for byteforce_action (patched in place; safe to run twice).
-- * Every queued phone change carries a unique op_id. A change whose op_id was already
--   applied is ignored, so a retry after a dropped connection never saves twice.
-- * Changes with an op_id skip the strict version check (they were made offline) and
--   find custom categories by NAME, so another phone adding/deleting categories in the
--   meantime cannot point an expense at the wrong category. Missing category -> Other.
-- * The last 300 op_ids are kept in data.ops and never returned to the app.
-- Requests without op_id (older app builds) behave exactly as before.
do $m$
declare def text; patched text;
 procedure_text text;
begin
 def := pg_get_functiondef('public.byteforce_action(jsonb)'::regprocedure);
 if position('op_id' in def) > 0 then return; end if;
 patched := def;

 -- helper: replace exactly one occurrence or stop.
 create temporary table if not exists _bf_patch(old text, new text) on commit drop;
 delete from _bf_patch;
 insert into _bf_patch values
 (' return d || jsonb_build_object(',
  ' return (d - ''ops'') || jsonb_build_object('),
 (' if a <> ''state'' and (p->>''version'' is null or (p->>''version'')::bigint <> v) then',
  ' if p->>''op_id'' is not null and coalesce(p->>''op_id'','''') !~ ''^[0-9A-Fa-f-]{36}$'' then raise exception ''Invalid request''; end if;
 if a <> ''state'' and p->>''op_id'' is not null and coalesce(d->''ops'',''[]''::jsonb) ? (p->>''op_id'') then
  return (d - ''ops'') || jsonb_build_object(''today'',to_char(current_date,''YYYY-MM-DD''),''xp'',jsonb_array_length(d->''closed'')*100,''version'',v);
 end if;
 if a <> ''state'' and p->>''op_id'' is null and (p->>''version'' is null or (p->>''version'')::bigint <> v) then'),
 ('  i:=(p->>''category'')::integer-1;
  if i is null or i<0 or i>=c then raise exception ''Invalid category''; end if;',
  '  i:=(p->>''category'')::integer-1;
  if p->>''op_id'' is not null and i>=6 then
   select (x.ord+5)::integer, x.e->>''emoji'' into i, em from jsonb_array_elements(d->''customCategories'') with ordinality as x(e,ord) where x.e->>''name''=p->>''category_name'' limit 1;
   if i is null then i:=5; else p:=jsonb_set(p,''{category_emoji}'',to_jsonb(em)); end if;
  end if;
  if i is null or i<0 or i>=c then raise exception ''Invalid category''; end if;'),
 ('  if i is null or i<6 or i>=c then raise exception ''Default categories cannot be deleted''; end if;',
  '  if p->>''op_id'' is not null then
   select (x.ord+5)::integer, x.e->>''emoji'' into i, em from jsonb_array_elements(d->''customCategories'') with ordinality as x(e,ord) where x.e->>''name''=p->>''name'' limit 1;
   if i is not null then p:=jsonb_set(p,''{emoji}'',to_jsonb(em)); end if;
  end if;
  if i is null or i<6 or i>=c then raise exception ''Default categories cannot be deleted''; end if;'),
 (' if a<>''state'' then v:=v+1;update',
  ' if a<>''state'' and p->>''op_id'' is not null then
  d:=jsonb_set(d,''{ops}'',(select coalesce(jsonb_agg(s.x order by s.o),''[]''::jsonb) from (select t.x,t.o from jsonb_array_elements(coalesce(d->''ops'',''[]''::jsonb)||jsonb_build_array(p->>''op_id'')) with ordinality as t(x,o) order by t.o desc limit 300) s),true);
 end if;
 if a<>''state'' then v:=v+1;update');

 for procedure_text in select old from _bf_patch loop
  if (length(patched) - length(replace(patched, procedure_text, ''))) <> length(procedure_text) then
   raise exception 'byteforce_action did not match the expected shape at: %', left(procedure_text, 60);
  end if;
  patched := replace(patched, procedure_text, (select new from _bf_patch where old = procedure_text));
 end loop;
 execute patched;
end $m$;
