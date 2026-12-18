begin;

-- Keep pre-existing items unattributed. Their creation identity is unavailable.
alter table public.items add column created_by uuid;
alter table public.items alter column created_by set default auth.uid();

create or replace function public.manage_item_users(test_id text)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.shared s
    where s.item_id = test_id
      and s.user_id = (select auth.uid())
      and s.full_access is true
  );
$$;

create function public.can_create_initial_item_grant(target_item_id text)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.items i
    where i.id = target_item_id
      and i.created_by = (select auth.uid())
      and not exists (
        select 1 from public.shared s where s.item_id = i.id
      )
  );
$$;

revoke all on function public.can_create_initial_item_grant(text) from public;
grant execute on function public.can_create_initial_item_grant(text) to authenticated;

create function public.protect_item_identity()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.id is distinct from old.id
     or new.created_by is distinct from old.created_by then
    raise exception 'Item identity cannot be changed' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger protect_item_identity
before update on public.items
for each row execute function public.protect_item_identity();

drop policy "Insert for shared users" on public.items;
alter policy "Enable insert for authenticated users only" on public.items
  with check (created_by = (select auth.uid()));
alter policy "Update for shared users" on public.items to authenticated
  using (public.manage_item_users(id))
  with check (public.manage_item_users(id));

drop policy "Enable users to view " on public.shared;
drop policy "Enable users to view their own data only" on public.shared;
drop policy "Enable users to view their shared data" on public.shared;
drop policy "Enable insert for authenticated users only" on public.shared;

create policy "View relevant item grants" on public.shared
for select to authenticated using (
  user_id = (select auth.uid())
  or user_email = (select auth.email())
  or public.manage_item_users(item_id)
);

create policy "Create item grants" on public.shared
for insert to authenticated with check (
  public.manage_item_users(item_id)
  or (
    user_id = (select auth.uid())
    and user_email = (select auth.email())
    and full_access is true
    and expiration_date is null
    and public.can_create_initial_item_grant(item_id)
  )
);

create policy "Update or claim item grants" on public.shared
for update to authenticated
using (
  public.manage_item_users(item_id)
  or (
    user_id is null
    and user_email = (select auth.email())
    and expiration_date > now()
  )
)
with check (
  public.manage_item_users(item_id)
  or (
    user_id = (select auth.uid())
    and user_email = (select auth.email())
    and expiration_date is null
  )
);

create policy "Remove item grants" on public.shared
for delete to authenticated using (
  user_id = (select auth.uid())
  or public.manage_item_users(item_id)
);

-- A recipient may bind their account to an invitation while preserving
-- the grant and item chosen by the sender.
create function public.protect_item_grant_claim()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.id is distinct from old.id
     or new.item_id is distinct from old.item_id then
    raise exception 'Grant identity cannot be changed' using errcode = '42501';
  end if;

  if auth.uid() is not null
     and not public.manage_item_users(old.item_id)
     and (
       old.user_id is not null
       or old.user_email is distinct from auth.email()
       or old.expiration_date is null
       or old.expiration_date <= now()
       or new.user_id is distinct from auth.uid()
       or new.user_email is distinct from old.user_email
       or new.full_access is distinct from old.full_access
       or new.expiration_date is not null
     ) then
    raise exception 'Invalid invitation claim' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger protect_item_grant_claim
before update on public.shared
for each row execute function public.protect_item_grant_claim();

create function public.is_item_member(target_item_id text)
returns boolean
language sql stable
set search_path = ''
as $$
  select exists (
    select 1 from public.shared s
    where s.item_id = target_item_id
      and s.user_id = (select auth.uid())
  );
$$;

drop policy "Enable insert for authenticated users only" on public.transactions;
alter policy "Insert for shared users" on public.transactions to authenticated
  with check (public.is_item_member(item_id));
alter policy "Update for shared users" on public.transactions to authenticated
  using (public.is_item_member(item_id))
  with check (public.is_item_member(item_id));

create function public.protect_expense_management_fields()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if auth.uid() is not null
     and (
       new.id is distinct from old.id
       or new.item_id is distinct from old.item_id
       or (
         (new.deleted is distinct from old.deleted
          or new.payoff_id is distinct from old.payoff_id)
         and not public.manage_item_users(old.item_id)
       )
     ) then
    raise exception 'Expense management fields cannot be changed' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger protect_expense_management_fields
before update on public.transactions
for each row execute function public.protect_expense_management_fields();

-- A split edit can insert, update, and remove operation rows.
-- Require a visible parent expense in the same group for each operation.
alter table public.operations enable row level security;

create policy "Require group membership for expense splits" on public.operations
as restrictive for all to public
using (
  exists (
    select 1 from public.transactions t
    where t.id = operations.transaction_id and t.item_id = operations.item_id
      and public.is_item_member(t.item_id)
  )
)
with check (
  exists (
    select 1 from public.transactions t
    where t.id = operations.transaction_id and t.item_id = operations.item_id
      and public.is_item_member(t.item_id)
  )
);

create policy "Group members can view expense splits" on public.operations
for select to authenticated using (public.is_item_member(item_id));
create policy "Group members can insert expense splits" on public.operations
for insert to authenticated with check (public.is_item_member(item_id));
create policy "Group members can update expense splits" on public.operations
for update to authenticated using (public.is_item_member(item_id));
create policy "Group members can remove expense splits" on public.operations
for delete to authenticated using (public.is_item_member(item_id));

commit;
