-- =====================================================================
--  BYTE FORCE - 005_cents.sql (SQL): money with cents
--
--  What it is for:
--    UZS is stored in whole so'm; USD, EUR ... are stored in cents (4.50 = 450),
--    so there are no rounding mistakes with decimal numbers.
--
--  AI assistance: parts of this file were written with the help of an AI assistant
--  (Claude, by Anthropic). Our team reviewed it and can explain it.
-- =====================================================================

-- Cents support. Safe to run twice.
-- Amounts are stored as whole numbers in the currency's smallest unit:
--   AFN, UZS, IRR, JPY, KZT, KGS (and "no currency yet"): whole units, as before.
--   Every other currency: cents (4.50 USD is stored as 450).
-- Changing currency between the two groups rescales stored amounts (x100 or /100,
-- rounded, never below 1). Exchange rates are NOT applied.
-- One-time: accounts that already chose a cents currency get their amounts x100.
-- Must match ZERO_DEC in Project/phone.html and Decimals() in Project/PhoneCloud.mm.
do $m$
declare def text; anchor text := '  d:=jsonb_set(d,''{currency}'',to_jsonb(p->>''code''),true);';
begin
 def := pg_get_functiondef('public.byteforce_action(jsonb)'::regprocedure);
 if position('rescale amounts' in def) = 0 then
  if (length(def) - length(replace(def, anchor, ''))) <> length(anchor) then raise exception 'byteforce_action shape changed; not patched'; end if;
  execute replace(def, anchor, '  -- rescale amounts when moving between whole-unit and cents currencies
  if (case when coalesce(d->>''currency'','''') in ('''',''AFN'',''UZS'',''IRR'',''JPY'',''KZT'',''KGS'') then 0 else 2 end)
     <> (case when p->>''code'' in (''AFN'',''UZS'',''IRR'',''JPY'',''KZT'',''KGS'') then 0 else 2 end) then
   if p->>''code'' in (''AFN'',''UZS'',''IRR'',''JPY'',''KZT'',''KGS'') then
    select coalesce(jsonb_agg(jsonb_set(e,''{amount}'',to_jsonb(greatest(1::bigint,((e->>''amount'')::bigint+50)/100))) order by ord),''[]''::jsonb) into entry from jsonb_array_elements(d->''expenses'') with ordinality as x(e,ord);
    d:=jsonb_set(d,''{expenses}'',entry);
    select coalesce(jsonb_object_agg(b.k,to_jsonb(greatest(1::bigint,(b.v::text::bigint+50)/100))),''{}''::jsonb) into entry from jsonb_each(d->''budgets'') as b(k,v);
    d:=jsonb_set(d,''{budgets}'',entry);
   else
    select coalesce(jsonb_agg(jsonb_set(e,''{amount}'',to_jsonb((e->>''amount'')::bigint*100)) order by ord),''[]''::jsonb) into entry from jsonb_array_elements(d->''expenses'') with ordinality as x(e,ord);
    d:=jsonb_set(d,''{expenses}'',entry);
    select coalesce(jsonb_object_agg(b.k,to_jsonb(b.v::text::bigint*100)),''{}''::jsonb) into entry from jsonb_each(d->''budgets'') as b(k,v);
    d:=jsonb_set(d,''{budgets}'',entry);
   end if;
  end if;
' || anchor);
 end if;
end $m$;

-- One-time conversion of existing cents-currency accounts (marked so it never runs twice).
update public.byteforce_tracker t set
 data = jsonb_set(jsonb_set(jsonb_set(t.data,
   '{expenses}', (select coalesce(jsonb_agg(jsonb_set(e,'{amount}',to_jsonb((e->>'amount')::bigint*100)) order by ord),'[]'::jsonb) from jsonb_array_elements(t.data->'expenses') with ordinality as x(e,ord))),
   '{budgets}', (select coalesce(jsonb_object_agg(b.k,to_jsonb(b.v::text::bigint*100)),'{}'::jsonb) from jsonb_each(t.data->'budgets') as b(k,v))),
   '{minor}', 'true'::jsonb, true),
 version = t.version + 1, updated_at = now()
where not (t.data ? 'minor') and coalesce(t.data->>'currency','') not in ('','AFN','UZS','IRR','JPY','KZT','KGS');
update public.byteforce_tracker t set data = jsonb_set(t.data,'{minor}','true'::jsonb,true)
where not (t.data ? 'minor');
