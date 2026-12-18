begin;

create schema if not exists private;

create table private.expense_edit_receipts (
  account_id uuid not null,
  edit_id uuid not null,
  item_id text not null references public.items(id) on delete cascade,
  expense_id text not null,
  primary key (account_id, edit_id)
);

alter table private.expense_edit_receipts enable row level security;
revoke all on table private.expense_edit_receipts from public, anon, authenticated;

create function public.save_expense_edit(edit_id uuid, expense jsonb, splits jsonb)
returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  account uuid := auth.uid();
  incoming public.transactions%rowtype;
  current_expense public.transactions%rowtype;
  saved_expense_id text;
  saved_splits integer;
begin
  if account is null then
    raise exception 'Sign in to edit an expense' using errcode = '42501';
  end if;

  if edit_id is null or pg_catalog.jsonb_typeof(expense) is distinct from 'object'
      or pg_catalog.jsonb_typeof(splits) is distinct from 'array' then
    raise exception 'Invalid expense edit' using errcode = '22023';
  end if;

  incoming := pg_catalog.jsonb_populate_record(null::public.transactions, expense);

  -- The expense lock serializes complete edits from different devices.
  select t.* into current_expense from public.transactions t
  where t.id = incoming.id and public.is_item_member(t.item_id)
  for update;
  if not found then
    raise exception 'Group membership is required to edit this expense' using errcode = '42501';
  end if;

  -- Recheck after the expense lock and hold the grant through the save.
  perform 1 from public.shared s
  where s.item_id = current_expense.item_id and s.user_id = account
  for share;
  if not found then
    raise exception 'Group membership is required to edit this expense' using errcode = '42501';
  end if;

  insert into private.expense_edit_receipts (account_id, edit_id, item_id, expense_id)
  values (account, edit_id, current_expense.item_id, current_expense.id::text)
  on conflict on constraint expense_edit_receipts_pkey do nothing;
  if not found then
    select r.expense_id into saved_expense_id from private.expense_edit_receipts r
    where r.account_id = account and r.edit_id = save_expense_edit.edit_id;
    if saved_expense_id is distinct from current_expense.id::text then
      raise exception 'Edit ID already belongs to another expense' using errcode = '22023';
    end if;
    return;
  end if;

  if incoming.item_id is distinct from current_expense.item_id
      or incoming.description is null or incoming.value is null or incoming.date is null
      or not exists (
        select 1 from public.members m
        where m.id = incoming.member_id and m.item_id = current_expense.item_id
      )
      or exists (
        select 1 from pg_catalog.jsonb_populate_recordset(null::public.operations, splits) o
        where o.id is null or o.value is null or o.timestamp is null
          or not exists (
            select 1 from public.members m
            where m.id = o.member_id and m.item_id = current_expense.item_id
          )
      ) then
    raise exception 'Invalid expense or splits for this group' using errcode = '22023';
  end if;

  update public.transactions t
  set description = incoming.description, value = incoming.value,
      date = incoming.date, member_id = incoming.member_id
  where t.id = current_expense.id;

  delete from public.operations o
  where o.transaction_id = current_expense.id and o.item_id = current_expense.item_id
    and not exists (
      select 1 from pg_catalog.jsonb_populate_recordset(null::public.operations, splits) incoming_split
      where incoming_split.id = o.id
    );

  insert into public.operations as stored (id, transaction_id, item_id, member_id, value, timestamp)
  select o.id, current_expense.id, current_expense.item_id, o.member_id, o.value, o.timestamp
  from pg_catalog.jsonb_populate_recordset(null::public.operations, splits) o
  on conflict (id) do update
  set member_id = excluded.member_id, value = excluded.value, timestamp = excluded.timestamp
  where stored.transaction_id = current_expense.id and stored.item_id = current_expense.item_id;
  get diagnostics saved_splits = row_count;
  if saved_splits <> pg_catalog.jsonb_array_length(splits) then
    raise exception 'A split belongs to another expense' using errcode = '22023';
  end if;
end;
$$;

revoke all on function public.save_expense_edit(uuid, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.save_expense_edit(uuid, jsonb, jsonb) to authenticated;

commit;
