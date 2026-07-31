-- Rider X — verificação do Hotfix 10.16
select
  exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'profiles'
      and column_name = 'tax_document'
  ) as tax_document_instalado,
  exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'profiles'
      and column_name = 'tax_document_type'
  ) as tax_document_type_instalado,
  to_regprocedure('public.is_valid_cpf(text)') is not null as valida_cpf_instalada,
  to_regprocedure('public.is_valid_cnpj(text)') is not null as valida_cnpj_instalada,
  to_regprocedure('public.set_my_tax_document_rpc(text)') is not null as rpc_instalada;

select
  public.is_valid_cpf('52998224725') as cpf_valido,
  not public.is_valid_cpf('11111111111') as cpf_repetido_rejeitado,
  public.is_valid_cnpj('11222333000181') as cnpj_valido,
  not public.is_valid_cnpj('00000000000000') as cnpj_repetido_rejeitado;
