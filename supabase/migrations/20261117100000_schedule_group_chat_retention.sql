-- VocaLatinum: automatische Bereinigung abgelaufener Gruppenchat-Nachrichten
begin;

create extension if not exists pg_cron with schema pg_catalog;

select cron.schedule(
  'vocalatinum-purge-expired-group-messages',
  '15 3 * * *',
  'select public.purge_expired_group_messages();'
);

commit;
