-- Rider X - Hotfix 10.46.3
-- Corrige a persistência do provedor Asaas, a conciliação final da corrida
-- e melhora a consulta de eventos de webhook pendentes.

-- A Etapa 10.40 criou este normalizador quando o sistema era Stripe-only.
-- A função continua ligada aos triggers existentes, então ela precisa aceitar
-- explicitamente o Asaas depois da ativação multigateway da Etapa 10.46.
create or replace function public.normalize_stripe_only_provider()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.payment_channel = 'online' then
    if coalesce(new.payment_provider, '') not in ('stripe', 'asaas') then
      new.payment_provider := 'stripe';
    end if;
  elsif new.payment_channel = 'physical' then
    new.payment_provider := 'driver_physical';
  end if;
  return new;
end;
$$;

-- O fechamento da corrida deve preservar o provedor real das transações
-- aprovadas. Antes deste hotfix, qualquer Pix Asaas era regravado como Stripe.
create or replace function public.normalize_hybrid_payment_on_finish()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_paid_total numeric(12,2);
  v_reference text;
  v_paid_at timestamptz;
  v_provider text;
  v_fee_percent numeric(5,2);
begin
  if new.status = 'completed' and old.status is distinct from 'completed' then
    select
      coalesce(sum(amount - coalesce(refunded_amount, 0)), 0)::numeric(12,2),
      max(paid_at)
      into v_paid_total, v_paid_at
      from public.payment_transactions
     where (ride_id = new.id or ride_request_id = new.ride_request_id)
       and status in ('approved', 'partially_refunded')
       and payment_purpose in ('ride_fare', 'route_adjustment');

    select pt.provider_payment_id, pt.provider
      into v_reference, v_provider
      from public.payment_transactions pt
     where (pt.ride_id = new.id or pt.ride_request_id = new.ride_request_id)
       and pt.status in ('approved', 'partially_refunded')
       and pt.payment_purpose in ('ride_fare', 'route_adjustment')
     order by coalesce(pt.paid_at, pt.created_at) desc
     limit 1;

    if v_paid_total > 0 then
      v_fee_percent := greatest(0, coalesce(
        nullif(new.fare_snapshot ->> 'platform_fee_percent', '')::numeric,
        15
      ));
      new.final_price := v_paid_total;
      new.platform_fee := round((v_paid_total * v_fee_percent / 100)::numeric, 2);
      new.driver_earning := greatest(0, v_paid_total - new.platform_fee);
      new.payment_status := 'paid';
      new.payment_provider := case
        when v_provider in ('stripe', 'asaas') then v_provider
        else coalesce(nullif(new.payment_provider, ''), 'stripe')
      end;
      new.payment_reference := v_reference;
      new.payment_confirmed_at := coalesce(v_paid_at, now());
      new.paid_at := coalesce(v_paid_at, new.paid_at, now());
    elsif new.payment_channel = 'physical' then
      new.payment_status := 'pending_driver_confirmation';
      new.payment_provider := 'driver_physical';
      new.payment_reference := null;
      new.paid_at := null;
    else
      select pt.provider
        into v_provider
        from public.payment_transactions pt
       where (pt.ride_id = new.id or pt.ride_request_id = new.ride_request_id)
         and pt.payment_purpose in ('ride_fare', 'route_adjustment')
         and pt.provider in ('stripe', 'asaas')
       order by pt.created_at desc
       limit 1;

      new.payment_status := 'pending';
      new.payment_provider := coalesce(
        v_provider,
        case when new.payment_provider in ('stripe', 'asaas') then new.payment_provider end,
        'stripe'
      );
    end if;
  end if;
  return new;
end;
$$;

-- Repara registros criados entre a Etapa 10.46 e este hotfix, cuja transação
-- já era Asaas, mas o trigger legado havia deixado payment_provider = stripe.
update public.ride_requests rr
   set payment_provider = 'asaas',
       updated_at = now()
 where rr.payment_channel = 'online'
   and 'asaas' = (
     select pt.provider
       from public.payment_transactions pt
      where pt.ride_request_id = rr.id
        and pt.provider in ('stripe', 'asaas')
      order by pt.created_at desc
      limit 1
   );

update public.rides r
   set payment_provider = 'asaas',
       updated_at = now()
 where r.payment_channel = 'online'
   and 'asaas' = (
     select pt.provider
       from public.payment_transactions pt
      where (pt.ride_id = r.id or pt.ride_request_id = r.ride_request_id)
        and pt.provider in ('stripe', 'asaas')
      order by pt.created_at desc
      limit 1
   );

create index if not exists idx_payment_webhook_events_pending_provider
  on public.payment_webhook_events(provider, created_at)
  where processed_at is null;

notify pgrst, 'reload schema';
