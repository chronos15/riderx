select routine_name
from information_schema.routines
where routine_schema = 'public'
  and routine_name in (
    'get_my_ride_history_rpc',
    'get_my_ride_detail_rpc',
    'list_my_payment_methods_rpc',
    'upsert_payment_method_rpc',
    'confirm_simulated_payment_rpc',
    'submit_ride_rating_rpc',
    'get_driver_ratings_rpc',
    'create_support_ticket_rpc',
    'list_my_support_tickets_rpc',
    'get_driver_earnings_summary_rpc',
    'admin_financial_overview_rpc'
  )
order by routine_name;

select table_name
from information_schema.tables
where table_schema = 'public'
  and table_name in ('payment_methods', 'ratings', 'support_tickets', 'rides')
order by table_name;
