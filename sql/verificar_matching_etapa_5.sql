-- Rode este arquivo depois da migration 007 para validar o matching.
select public.matching_diagnostics_rpc() as diagnostico_matching;

select
  rr.id,
  rr.status,
  rr.pickup_address,
  rr.destination_address,
  rr.search_radius_km,
  rr.search_started_at,
  rr.search_expires_at,
  count(ro.id) as ofertas
from public.ride_requests rr
left join public.ride_offers ro on ro.ride_request_id = rr.id
where rr.created_at > now() - interval '2 hours'
group by rr.id
order by rr.created_at desc
limit 10;

select
  d.id,
  p.name,
  d.approval_status,
  d.is_online,
  d.current_lat,
  d.current_lng,
  d.last_location_at,
  count(ro.id) filter (where ro.status = 'pending') as ofertas_pendentes
from public.drivers d
left join public.profiles p on p.id = d.user_id
left join public.ride_offers ro on ro.driver_id = d.id
group by d.id, p.name
order by d.updated_at desc;
