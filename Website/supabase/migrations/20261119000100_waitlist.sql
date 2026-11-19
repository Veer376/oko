begin;

create table public.waitlist_entries (
  id uuid primary key default gen_random_uuid(),
  email text not null unique,
  created_at timestamptz not null default now(),
  constraint valid_waitlist_email check (
    email = lower(btrim(email)) and length(email) <= 254
    and email ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
  )
);

create table public.waitlist_rate_limits (
  fingerprint text not null check (fingerprint ~ '^[a-f0-9]{64}$'),
  window_start timestamptz not null,
  attempts integer not null check (attempts between 1 and 5),
  primary key (fingerprint, window_start)
);
create index waitlist_rate_limits_window on public.waitlist_rate_limits (window_start);

alter table public.waitlist_entries enable row level security;
alter table public.waitlist_rate_limits enable row level security;
revoke all on public.waitlist_entries, public.waitlist_rate_limits from public, anon, authenticated, service_role;

-- One transaction serializes concurrent submissions from a client before inserting.
create function public.join_waitlist(signup_email text, client_fingerprint text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  attempt integer;
begin
  if client_fingerprint is null or client_fingerprint !~ '^[a-f0-9]{64}$' then
    raise exception 'Invalid client identifier';
  end if;
  delete from public.waitlist_rate_limits where window_start < now() - interval '1 day';
  insert into public.waitlist_rate_limits (fingerprint, window_start, attempts)
    values (client_fingerprint, date_trunc('hour', now()), 1)
    on conflict (fingerprint, window_start) do update
      set attempts = public.waitlist_rate_limits.attempts + 1
      where public.waitlist_rate_limits.attempts < 5
    returning attempts into attempt;
  if attempt is null then return false; end if;
  insert into public.waitlist_entries (email) values (lower(btrim(signup_email)))
    on conflict (email) do nothing;
  return true;
end;
$$;

revoke all on function public.join_waitlist(text, text) from public, anon, authenticated;
grant execute on function public.join_waitlist(text, text) to service_role;

commit;
