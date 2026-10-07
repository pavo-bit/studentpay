-- 016_storage.sql — private buckets for avatars/receipts (auth-gated).
insert into storage.buckets (id, name, public)
values ('avatars', 'avatars', false), ('receipts', 'receipts', false)
on conflict (id) do nothing;

drop policy if exists p_avatars_self on storage.objects;
create policy p_avatars_self on storage.objects
  for all using (bucket_id = 'avatars' and auth.uid()::text = (storage.foldername(name))[1])
  with check (bucket_id = 'avatars' and auth.uid()::text = (storage.foldername(name))[1]);

drop policy if exists p_receipts_self on storage.objects;
create policy p_receipts_self on storage.objects
  for all using (bucket_id = 'receipts' and auth.uid()::text = (storage.foldername(name))[1])
  with check (bucket_id = 'receipts' and auth.uid()::text = (storage.foldername(name))[1]);
