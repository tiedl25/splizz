begin;

create schema if not exists private;

-- Keep link tokens out of the membership table and PowerSync's shared rows.
create table private.reusable_item_invitations (
  id text primary key default pg_catalog.gen_random_uuid()::text,
  item_id text not null references public.items(id) on delete cascade,
  full_access boolean not null,
  expires_at timestamptz not null
);

alter table private.reusable_item_invitations enable row level security;
revoke all on table private.reusable_item_invitations from public, anon, authenticated;

-- Preserve unexpired reusable links without moving any assigned grants or
-- email-addressed invitations. The item join excludes orphaned links.
with moved as (
  insert into private.reusable_item_invitations (id, item_id, full_access, expires_at)
  select s.id, s.item_id, coalesce(s.full_access, false), s.expiration_date
  from public.shared s
  join public.items i on i.id = s.item_id
  where s.user_id is null
    and nullif(pg_catalog.btrim(s.user_email), '') is null
    and s.expiration_date > now()
  returning id
)
delete from public.shared s using moved where s.id = moved.id;

create function public.create_reusable_item_invitation(
  target_item_id text,
  grant_full_access boolean
)
returns text
language plpgsql security definer
set search_path = ''
as $$
declare
  invitation_id text;
begin
  if auth.uid() is null or not public.manage_item_users(target_item_id) then
    raise exception 'Full access is required to share this group' using errcode = '42501';
  end if;

  insert into private.reusable_item_invitations (item_id, full_access, expires_at)
  values (target_item_id, grant_full_access, now() + interval '24 hours')
  returning id into invitation_id;

  return invitation_id;
end;
$$;

create function public.claim_reusable_item_invitation(invitation_id text)
returns text
language plpgsql security definer
set search_path = ''
as $$
declare
  account_id uuid := auth.uid();
  target_item_id text;
  invitation private.reusable_item_invitations%rowtype;
begin
  if account_id is null then
    return 'unavailable';
  end if;

  select link.item_id into target_item_id
  from private.reusable_item_invitations link
  where link.id = invitation_id;

  -- Lock the item before its link, matching the order of cascading deletes.
  -- This also serializes claims made through different links for one item.
  perform 1 from public.items i where i.id = target_item_id for update;
  if not found then
    return 'unavailable';
  end if;

  select link.* into invitation
  from private.reusable_item_invitations link
  where link.id = invitation_id
    and link.item_id = target_item_id
    and link.expires_at > pg_catalog.clock_timestamp()
  for update;

  if not found or invitation.expires_at <= pg_catalog.clock_timestamp() then
    return 'unavailable';
  end if;

  if exists (
    select 1 from public.shared s
    where s.item_id = invitation.item_id and s.user_id = account_id
  ) then
    return 'already_joined';
  end if;

  insert into public.shared (id, item_id, user_id, user_email, full_access)
  values (pg_catalog.gen_random_uuid()::text, invitation.item_id, account_id,
          auth.email(), invitation.full_access);

  return 'joined';
end;
$$;

revoke all on function public.create_reusable_item_invitation(text, boolean) from public, anon, authenticated;
revoke all on function public.claim_reusable_item_invitation(text) from public, anon, authenticated;
grant execute on function public.create_reusable_item_invitation(text, boolean) to authenticated;
grant execute on function public.claim_reusable_item_invitation(text) to authenticated;

commit;
