begin;

create function public.has_joined_invitation(invitation_id text, guest_link boolean)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.shared membership
    where membership.user_id = auth.uid()
      and membership.item_id in (
        select link.item_id from private.guest_item_invitations link
          where guest_link and link.id::text = invitation_id
        union all
        select link.item_id from private.reusable_item_invitations link
          where not guest_link and link.id = invitation_id
        union all
        select link.item_id from public.shared link
          where not guest_link and link.id = invitation_id
      )
  );
$$;

revoke all on function public.has_joined_invitation(text, boolean) from public, anon, authenticated;
grant execute on function public.has_joined_invitation(text, boolean) to authenticated;

commit;
