-- Seed de desenvolvimento.
-- Observação: usuários de auth devem ser criados pelo Supabase Auth.
-- Este seed cria tarifas e exemplos dependentes de UUIDs fictícios apenas como referência.

insert into public.fare_settings (
  city,
  base_fare,
  price_per_km,
  price_per_minute,
  minimum_fare,
  platform_fee_percent,
  search_radius_km,
  active
) values (
  'Goiânia',
  5.00,
  2.20,
  0.45,
  8.00,
  15.00,
  5.00,
  true
)
on conflict do nothing;
