-- 007_categories_seed.sql — stable category names; Flutter must not hardcode ids.
insert into public.transaction_categories (name) values
  ('Food'),('Transport'),('Shopping'),('Education'),('Utilities'),
  ('Entertainment'),('Health'),('Mess'),('Hostel'),('Other')
on conflict (name) do nothing;
