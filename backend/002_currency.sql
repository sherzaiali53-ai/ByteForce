-- =====================================================================
--  BYTE FORCE - 002_currency.sql (SQL): adds the currency setting
--
--  What it is for:
--    Lets each account choose its money type (UZS, USD, ...).
--
--  AI assistance: parts of this file were written with the help of an AI assistant
--  (Claude, by Anthropic). Our team reviewed it and can explain it.
-- =====================================================================

-- Adds the per-account currency setting (action 'currency') to byteforce_action.
-- Patches the live function in place so nothing else in it changes. Safe to run twice.
-- The code list must match CURRENCIES in Project/phone.html.
do $m$
declare def text; patched text;
begin
 def := pg_get_functiondef('public.byteforce_action(jsonb)'::regprocedure);
 if position('a=''currency''' in def) > 0 then return; end if;
 patched := replace(def, 'elsif a=''reward'' then',
  'elsif a=''currency'' then
  if coalesce(p->>''code'','''') not in (''USD'',''EUR'',''GBP'',''AFN'',''RUB'',''UZS'',''TJS'',''KZT'',''KGS'',''TRY'',''IRR'',''PKR'',''INR'',''AED'',''SAR'',''QAR'',''UAH'',''PLN'',''SEK'',''NOK'',''DKK'',''CHF'',''CAD'',''AUD'',''CNY'',''JPY'') then raise exception ''Invalid currency''; end if;
  d:=jsonb_set(d,''{currency}'',to_jsonb(p->>''code''),true);
 elsif a=''reward'' then');
 if patched = def or (length(patched) - length(replace(patched, 'elsif a=''currency''', ''))) <> length('elsif a=''currency''') then
  raise exception 'byteforce_action did not match the expected shape; not patched';
 end if;
 execute patched;
end $m$;
