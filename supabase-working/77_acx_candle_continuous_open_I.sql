-- 77 / ACX 캔들 시가 연속 연결 — 새 봉의 시가를 직전 봉 종가로 잇는다.
-- 76번까지 적용된 DB에서 실행. 01~76번 파일은 건드리지 않는다. (운영 gemu / idzbckhztsdnzablelaf 무변경)
--
-- 문제: _acx_candle 이 새 버킷을 만들 때 시가 o 를 그 분 첫 체결가(p_price)로 그냥 넣었다.
--   그래서 직전 봉 종가와 다음 봉 시가가 어긋나고(1분봉 실측 평균 0.5~1.5%, 최대 6.5%),
--   차트에서 봉 몸통이 공중에 떠 보이며 옆 봉과 높이가 끊겼다.
-- 해결:
--   1) 새 봉의 시가 o = 직전 버킷 종가(prev_c), 직전 봉이 없으면 현재가
--      고가 h = greatest(prev_c, p_price), 저가 l = least(prev_c, p_price), 종가 c = p_price
--      같은 버킷에 체결이 더 들어오면 o 는 그대로 두고 h/l/c/volume 만 갱신한다(기존 동작 유지).
--      h/l 이 prev_c 를 감싸므로 봉 사이 빈틈이 꼬리로 이어져 보인다.
--   2) 이미 쌓인 acx_candles 도 lag(c) 로 한 번에 보정해 기존 차트도 즉시 이어진다.
--      보정은 o/h/l 만 만지고 c·volume 은 건드리지 않으므로 다음 봉의 기준값은 그대로다.
--      (두 번 실행해도 o = prev_c 인 행은 대상이 아니라 변화가 없다.)
--   3) 이 시장은 acx_tick 이 휴장에도 1분마다 0 거래량 봉을 남기므로
--      1분·5분·60분·일·주 모두 봉 사이 시간이 비지 않는다. 그래서 모든 주기에서 직전 봉 종가로 잇는다.
BEGIN;
SELECT pg_advisory_xact_lock(691210,1); -- acx_tick 과 같은 잠금. 틱과 겹치면 기다렸다가 실행한다.

CREATE OR REPLACE FUNCTION public._acx_candle(p_symbol text, p_price bigint, p_qty bigint, p_time timestamp with time zone DEFAULT clock_timestamp())
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE n int; b timestamptz; prev_c bigint; o_px bigint; BEGIN
 FOREACH n IN ARRAY ARRAY[1,5,60,1440,10080] LOOP
  b:=CASE WHEN n=10080 THEN date_trunc('week',p_time AT TIME ZONE 'Asia/Seoul') AT TIME ZONE 'Asia/Seoul' WHEN n=1440 THEN date_trunc('day',p_time AT TIME ZONE 'Asia/Seoul') AT TIME ZONE 'Asia/Seoul' ELSE to_timestamp(floor(extract(epoch FROM p_time)/(n*60))*(n*60)) END;
  -- 직전 봉 종가: 새 봉의 시가를 여기에 붙인다.
  SELECT k.c INTO prev_c FROM public.acx_candles k WHERE k.symbol=p_symbol AND k.period=n AND k.bucket<b ORDER BY k.bucket DESC LIMIT 1;
  o_px:=coalesce(prev_c,p_price);
  INSERT INTO public.acx_candles(symbol,period,bucket,o,h,l,c,volume)
   VALUES(p_symbol,n,b,o_px,greatest(o_px,p_price),least(o_px,p_price),p_price,p_qty)
   ON CONFLICT(symbol,period,bucket) DO UPDATE SET h=greatest(acx_candles.h,excluded.h),l=least(acx_candles.l,excluded.l),c=excluded.c,volume=acx_candles.volume+excluded.volume;
 END LOOP;
END $function$;

-- 기존 봉 일괄 연결 보정(1회). lag(c) 는 갱신 전 스냅샷 값이라 모든 행이 같은 기준을 쓴다.
WITH x AS (
 SELECT k.symbol, k.period, k.bucket, k.o, k.h, k.l, k.c,
        lag(k.c) OVER (PARTITION BY k.symbol, k.period ORDER BY k.bucket) AS prev_c
 FROM public.acx_candles k
)
UPDATE public.acx_candles t
   SET o = x.prev_c,
       h = greatest(x.h, x.prev_c),
       l = least(x.l, x.prev_c)
  FROM x
 WHERE t.symbol=x.symbol AND t.period=x.period AND t.bucket=x.bucket
   AND x.prev_c IS NOT NULL
   AND (t.o<>x.prev_c OR t.h<x.prev_c OR t.l>x.prev_c);

COMMIT;
