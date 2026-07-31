-- Verificação da Etapa 6.11
select routine_name
from information_schema.routines
where routine_schema = 'public'
  and routine_name in (
    'ensure_driver_profile_rpc',
    'accept_driver_terms_rpc',
    'submit_driver_for_review_rpc',
    'set_driver_online_v2'
  )
order by routine_name;

select id, name, public, file_size_limit, allowed_mime_types
from storage.buckets
where id in ('driver-documents', 'driver-vehicles')
order by id;

select column_name, data_type
from information_schema.columns
where table_schema = 'public'
  and table_name = 'vehicles'
  and column_name in (
    'vehicle_type',
    'photo_url',
    'is_primary',
    'registration_document_url',
    'notes'
  )
order by column_name;
