begin;

create table private.guest_item_invitations (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  item_id text not null unique references public.items(id) on delete cascade,
  expires_at timestamptz not null
);
alter table private.guest_item_invitations enable row level security;
revoke all on private.guest_item_invitations from public, anon, authenticated;

create policy "Guests cannot create groups" on public.items
as restrictive for insert to authenticated
with check (not coalesce((auth.jwt()->>'is_anonymous')::boolean, false));

create function public.manage_guest_invitation(target_item_id text, action text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  link_id uuid;
begin
  perform 1 from public.items where id = target_item_id for update;
  if not found or auth.uid() is null or not public.manage_item_users(target_item_id) then
    raise exception 'Full access is required' using errcode = '42501';
  end if;
  case action
    when 'create' then
      insert into private.guest_item_invitations (item_id, expires_at)
      values (target_item_id, now() + interval '24 hours')
      on conflict (item_id) do update
        set id = excluded.id, expires_at = excluded.expires_at
      returning id into link_id;
    when 'disable' then
      delete from private.guest_item_invitations where item_id = target_item_id;
    when 'remove_guests' then
      delete from private.guest_item_invitations where item_id = target_item_id;
      delete from public.shared s using auth.users u
      where s.item_id = target_item_id and s.user_id = u.id
        and u.is_anonymous and not coalesce(s.full_access, false);
    else
      raise exception 'Invalid guest invitation action';
  end case;
  return link_id;
end;
$$;

create function public.claim_guest_invitation(invitation_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  target_item_id text;
begin
  if auth.uid() is null then return null; end if;
  select item_id into target_item_id from private.guest_item_invitations
  where id = invitation_id;
  perform 1 from public.items where id = target_item_id for update;
  if not found or not exists (
    select 1 from private.guest_item_invitations
    where id = invitation_id and item_id = target_item_id
      and expires_at > pg_catalog.clock_timestamp()
  ) then
    return null;
  end if;
  if not exists (
    select 1 from public.shared where item_id = target_item_id and user_id = auth.uid()
  ) then
    insert into public.shared (id, item_id, user_id, user_email, full_access)
    values (pg_catalog.gen_random_uuid()::text, target_item_id, auth.uid(), auth.email(), false);
  end if;
  return target_item_id;
end;
$$;

-- Anonymous sessions can only join through links explicitly enabled for guests.
alter function public.claim_reusable_item_invitation(text) rename to claim_regular_item_invitation_internal;
revoke all on function public.claim_regular_item_invitation_internal(text) from public, anon, authenticated;
create function public.claim_reusable_item_invitation(invitation_id text)
returns text language plpgsql security definer set search_path = '' as $$
begin
  if coalesce((auth.jwt()->>'is_anonymous')::boolean, false) then
    return 'unavailable';
  end if;
  return public.claim_regular_item_invitation_internal(invitation_id);
end;
$$;

revoke all on function public.manage_guest_invitation(text, text), public.claim_guest_invitation(uuid), public.claim_reusable_item_invitation(text) from public, anon, authenticated;
grant execute on function public.manage_guest_invitation(text, text), public.claim_guest_invitation(uuid), public.claim_reusable_item_invitation(text) to authenticated;
commit;
