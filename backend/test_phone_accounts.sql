-- =====================================================================
--  BYTE FORCE - test_phone_accounts.sql (SQL): database tests
--
--  What it is for:
--    Makes two fake test users and checks that user A can NOT see user B's
--    data. Everything is undone at the end (ROLLBACK), nothing is kept.
--
--  AI assistance: parts of this file were written with the help of an AI assistant
--  (Claude, by Anthropic). Our team reviewed it and can explain it.
-- =====================================================================

-- Test identities exist ONLY inside this transaction. ROLLBACK removes all fixtures.
-- This does not send email, create real customer accounts, or touch Mac files.
begin;
insert into auth.users(id,email,email_confirmed_at) values
 ('b0f00000-0000-4000-8000-000000000001','byteforce-test-a@example.invalid',now()),
 ('b0f00000-0000-4000-8000-000000000002','byteforce-test-b@example.invalid',now()),
 ('b0f00000-0000-4000-8000-000000000003','byteforce-test-unverified@example.invalid',null);
set local role authenticated;
select set_config('request.jwt.claim.sub','b0f00000-0000-4000-8000-000000000001',true);
do $$
declare s jsonb; m text:=to_char(current_date-interval '1 month','YYYY-MM');dt text:=to_char(date_trunc('month',current_date)-interval '1 day','YYYY-MM-DD');caught boolean;
begin
 s:=public.byteforce_action('{}');
 if jsonb_array_length(s->'expenses')<>0 then raise exception 'New account not empty';end if;
 s:=public.byteforce_action(jsonb_build_object('action','category','name','Кофе / Qahva','emoji','☕','version',0));
 s:=public.byteforce_action(jsonb_build_object('action','expense','amount','10000','category','7','category_name','Кофе / Qahva','category_emoji','☕','date',dt,'note','Test only','version',1));
 caught:=false;begin perform public.byteforce_action(jsonb_build_object('action','budget','month',m,'amount','50000','version',0));exception when serialization_failure then caught:=true;end;
 if not caught then raise exception 'Stale save was accepted';end if;
 s:=public.byteforce_action(jsonb_build_object('action','delete_category','category','7','name','Кофе / Qahva','emoji','☕','version',2));
 if jsonb_array_length(s->'expenses')<>1 or (s->'expenses'->0->>'category')::integer<>5 then raise exception 'Expense lost during category deletion';end if;
 s:=public.byteforce_action(jsonb_build_object('action','budget','month',m,'amount','50000','version',3));
 s:=public.byteforce_action(jsonb_build_object('action','reward','month',m,'version',4));
 if (s->>'xp')::integer<>100 then raise exception 'Reward failed';end if;
 caught:=false;begin perform public.byteforce_action(jsonb_build_object('action','reward','month',m,'version',5));exception when raise_exception then caught:=true;end;
 if not caught then raise exception 'Duplicate reward accepted';end if;
 caught:=false;begin perform public.byteforce_action(jsonb_build_object('action','expense','amount','1','category','1','date',dt,'version',5));exception when raise_exception then caught:=true;end;
 if not caught then raise exception 'Closed month accepted an expense';end if;
 caught:=false;begin update public.byteforce_tracker set data='{}' where user_id=auth.uid();exception when insufficient_privilege then caught:=true;end;
 if not caught then raise exception 'Client could write table directly';end if;
end $$;
select set_config('request.jwt.claim.sub','b0f00000-0000-4000-8000-000000000002',true);
do $$declare s jsonb;begin
 s:=public.byteforce_action('{}');if jsonb_array_length(s->'expenses')<>0 then raise exception 'User B sees user A records';end if;
 if(select count(*) from public.byteforce_tracker)<>1 then raise exception 'Row-level isolation failed';end if;
 if exists(select 1 from public.byteforce_tracker where user_id='b0f00000-0000-4000-8000-000000000001')then raise exception 'Another user row visible';end if;
 perform public.byteforce_delete_my_account();
 begin perform public.byteforce_action('{}');raise exception 'Deleted account regained access';exception when insufficient_privilege then null;end;
end $$;
select set_config('request.jwt.claim.sub','b0f00000-0000-4000-8000-000000000003',true);
do $$declare caught boolean:=false;begin
 begin perform public.byteforce_action('{}');exception when insufficient_privilege then caught:=true;end;
 if not caught then raise exception 'Unverified account accepted';end if;
end $$;
set local role anon;
do $$declare caught boolean:=false;begin
 begin perform public.byteforce_action('{}');exception when insufficient_privilege then caught:=true;end;
 if not caught then raise exception 'Anonymous access accepted';end if;
end $$;
reset role;
select 'PASS: isolation, unverified/anonymous denial, native-format fields, stale saves, category preservation, closed months, rewards, direct-write denial, account deletion' as test_result;
rollback;
