-- 72 / 자동 시장 운영. 70,71 설치 및 테스트 후 실행. Supabase pg_cron 지원 필요.
CREATE EXTENSION IF NOT EXISTS pg_cron;
SELECT cron.schedule('acx-market-tick','* * * * *','SELECT public.acx_tick();');
-- 확인: SELECT jobid,jobname,schedule,active FROM cron.job WHERE jobname='acx-market-tick';
-- 중단: SELECT cron.unschedule('acx-market-tick');
