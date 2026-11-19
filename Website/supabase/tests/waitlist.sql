-- Execute against a migrated database. All test data is rolled back.
begin;
do $$
declare
  accepted boolean;
  n integer;
  fingerprint text := repeat('a', 64);
begin
  for n in 1..5 loop
    accepted := public.join_waitlist('oko-waitlist-sql-test@example.com', fingerprint);
    if not accepted then raise exception 'Expected the first five attempts to pass'; end if;
  end loop;
  if public.join_waitlist('oko-waitlist-sql-test@example.com', fingerprint) then
    raise exception 'The sixth attempt must be limited';
  end if;
  select count(*) into n from public.waitlist_entries where email = 'oko-waitlist-sql-test@example.com';
  if n <> 1 then raise exception 'Duplicate signup was not idempotent'; end if;
  if has_table_privilege('anon', 'public.waitlist_entries', 'SELECT')
    or has_table_privilege('authenticated', 'public.waitlist_entries', 'SELECT')
    or has_table_privilege('service_role', 'public.waitlist_entries', 'SELECT') then
    raise exception 'An API role can read emails directly';
  end if;
  if has_function_privilege('anon', 'public.join_waitlist(text,text)', 'EXECUTE')
    or has_function_privilege('authenticated', 'public.join_waitlist(text,text)', 'EXECUTE') then
    raise exception 'A public API role can bypass the signup endpoint';
  end if;
  if not has_function_privilege('service_role', 'public.join_waitlist(text,text)', 'EXECUTE') then
    raise exception 'The server cannot call the signup function';
  end if;
  if exists (select 1 from pg_class where oid in ('public.waitlist_entries'::regclass, 'public.waitlist_rate_limits'::regclass) and not relrowsecurity) then
    raise exception 'RLS is missing';
  end if;
end;
$$;
rollback;
