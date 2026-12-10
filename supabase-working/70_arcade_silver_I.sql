-- 70 / 실버 도입. 53,54 적용된 운영 DB 전용. 기존 코인 정수값 및 기존 SQL 파일 유지.
BEGIN;
SELECT pg_advisory_xact_lock(691210,1);
DO $$ BEGIN
 IF to_regprocedure('public._gemu_bank_rates(date)') IS NULL THEN RAISE EXCEPTION '54번 은행 SQL 필요'; END IF;
 IF to_regclass('public.acx_silver_migration') IS NOT NULL THEN RAISE EXCEPTION '70번 이미 적용됨: 재실행 금지'; END IF;
END $$;
CREATE TABLE public.acx_silver_migration(done_at timestamptz NOT NULL DEFAULT now());
INSERT INTO public.acx_silver_migration DEFAULT VALUES;
CREATE TABLE public.acx_cash_fraction(profile_id uuid PRIMARY KEY REFERENCES public.game_profiles(id) ON DELETE CASCADE, silver integer NOT NULL CHECK(silver BETWEEN 0 AND 999));
ALTER TABLE public.game_bank_accounts ALTER COLUMN balance TYPE numeric(24,3);
ALTER TABLE public.game_bank_ledger ALTER COLUMN amount TYPE numeric(24,3), ALTER COLUMN balance_after TYPE numeric(24,3);
DO $$ DECLARE c record; BEGIN
 FOR c IN SELECT conname,conrelid::regclass AS tbl FROM pg_constraint WHERE contype='c' AND conrelid IN ('public.game_bank_accounts'::regclass,'public.game_bank_loan_ledger'::regclass) AND pg_get_constraintdef(oid) LIKE '%trunc(%' LOOP
 EXECUTE format('ALTER TABLE %s DROP CONSTRAINT %I',c.tbl,c.conname); END LOOP;
END $$;
ALTER TABLE public.game_bank_accounts ADD CONSTRAINT acx_loan_debt_check CHECK(loan_debt>=0 AND loan_debt=trunc(loan_debt,3));
ALTER TABLE public.game_bank_loan_ledger ADD CONSTRAINT acx_loan_amount_check CHECK(amount<>0 AND amount=trunc(amount,3));
ALTER TABLE public.game_bank_ledger DROP CONSTRAINT IF EXISTS game_bank_ledger_kind_check;
ALTER TABLE public.game_bank_ledger ADD CONSTRAINT acx_bank_kind_check CHECK(kind IN ('deposit','withdraw','send','receive','interest','stock_reserve','stock_refund','stock_sale','stock_dividend','stock_liquidation'));
-- 기존 미지급 소수 코인도 보존: 1코인=1000실버, 1실버 미만은 새 ppm 잔여분으로.
UPDATE public.game_bank_accounts SET balance=balance+trunc(deposit_fraction_ppm/1000.0)/1000, deposit_fraction_ppm=mod(deposit_fraction_ppm,1000)*1000, loan_debt=loan_debt+trunc(loan_fraction_ppm/1000.0)/1000,loan_fraction_ppm=mod(loan_fraction_ppm,1000)*1000;
ALTER TABLE public.acx_cash_fraction ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.acx_silver_migration ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.acx_cash_fraction,public.acx_silver_migration FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public._acx_cash(p_id uuid) RETURNS bigint LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
 SELECT p.coins::bigint*1000+coalesce(f.silver,0) FROM public.game_profiles p LEFT JOIN public.acx_cash_fraction f ON f.profile_id=p.id WHERE p.id=p_id;
$$;
CREATE OR REPLACE FUNCTION public._acx_cash_delta(p_id uuid,p_delta bigint,p_reason text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE oldcoins integer; v bigint; newcoins integer;
BEGIN
 SELECT coins INTO oldcoins FROM public.game_profiles WHERE id=p_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'BANK_AUTH_REQUIRED'; END IF;
 v:=public._acx_cash(p_id)+p_delta;
 IF v<0 THEN RAISE EXCEPTION 'BANK_NO_CASH'; END IF;
 IF v>2147483647999 THEN RAISE EXCEPTION 'BANK_CASH_LIMIT'; END IF;
 newcoins:=(v/1000)::integer;
 UPDATE public.game_profiles SET coins=newcoins,updated_at=now() WHERE id=p_id;
 INSERT INTO public.acx_cash_fraction VALUES(p_id,(v%1000)::integer) ON CONFLICT(profile_id) DO UPDATE SET silver=excluded.silver;
 IF newcoins<>oldcoins THEN INSERT INTO public.coin_transactions(profile_id,amount,reason) VALUES(p_id,newcoins-oldcoins,p_reason); END IF;
END $$;
CREATE OR REPLACE FUNCTION public._gemu_bank_settle(p_id uuid,p_today date) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE a public.game_bank_accounts%ROWTYPE; d date; r public.game_bank_rate_history%ROWTYPE; u numeric; pay numeric; dp numeric:=0; lp numeric:=0; n integer;
BEGIN
 PERFORM pg_advisory_xact_lock_shared(541208,1);
 INSERT INTO public.game_bank_accounts(profile_id,settled_on) VALUES(p_id,p_today) ON CONFLICT DO NOTHING;
 SELECT * INTO a FROM public.game_bank_accounts WHERE profile_id=p_id FOR UPDATE;
 n:=p_today-a.settled_on; IF n<=0 THEN RETURN; END IF; d:=a.settled_on;
 WHILE d<p_today LOOP
  SELECT * INTO r FROM public.game_bank_rate_history WHERE effective_on<=d ORDER BY effective_on DESC LIMIT 1;
  u:=a.balance*1000*r.deposit_ppm+a.deposit_fraction_ppm; pay:=trunc(u/1000000); a.deposit_fraction_ppm:=mod(u,1000000)::integer; a.balance:=a.balance+pay/1000; dp:=dp+pay/1000;
  u:=a.loan_debt*1000*r.loan_ppm+a.loan_fraction_ppm; pay:=trunc(u/1000000); a.loan_fraction_ppm:=mod(u,1000000)::integer; a.loan_debt:=a.loan_debt+pay/1000; lp:=lp+pay/1000;
  d:=d+1;
 END LOOP;
 UPDATE public.game_bank_accounts SET balance=a.balance,deposit_fraction_ppm=a.deposit_fraction_ppm,interest_remainder=a.deposit_fraction_ppm/1000,loan_debt=a.loan_debt,loan_fraction_ppm=a.loan_fraction_ppm,settled_on=p_today WHERE profile_id=p_id;
 IF dp>0 THEN INSERT INTO public.game_bank_ledger(profile_id,kind,amount,balance_after,interest_days) VALUES(p_id,'interest',dp,a.balance,n); END IF;
 IF lp>0 THEN INSERT INTO public.game_bank_loan_ledger(profile_id,kind,amount,debt_after,interest_days) VALUES(p_id,'loan_interest',lp,a.loan_debt,n); END IF;
END $$;
CREATE OR REPLACE FUNCTION public._gemu_bank_snapshot(p_id uuid) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
 SELECT jsonb_build_object('ok',true,'nickname',p.nickname,'cash',(public._acx_cash(p_id)/1000.0)::numeric(24,3)::text,'balance',a.balance::text,'total',(public._acx_cash(p_id)/1000.0+a.balance)::numeric(24,3)::text,'silver_version',1,'cash_silver',public._acx_cash(p_id)::text,'balance_silver',(a.balance*1000)::bigint::text,'deposit_fraction_ppm',a.deposit_fraction_ppm,'settled_on',a.settled_on,
 'loan_debt',a.loan_debt::numeric(24,3)::text,'loan_fraction_ppm',a.loan_fraction_ppm,'loan_payoff',(a.loan_debt+CASE WHEN a.loan_fraction_ppm>0 THEN .001 ELSE 0 END)::numeric(24,3)::text,'loan_available',greatest(0,1000-a.loan_debt-CASE WHEN a.loan_fraction_ppm>0 THEN .001 ELSE 0 END)::numeric(24,3)::text,'loan_limit',1000,'rates',public._gemu_bank_rates((clock_timestamp() AT TIME ZONE 'Asia/Seoul')::date),
 'history',coalesce((SELECT jsonb_agg(to_jsonb(h) ORDER BY h.created_at DESC,h.kind,h.id DESC) FROM (SELECT * FROM ((SELECT id,kind,amount::numeric(24,3)::text,balance_after::numeric(24,3)::text,NULL::text AS debt_after,counterparty,interest_days,created_at FROM public.game_bank_ledger WHERE profile_id=p_id ORDER BY id DESC LIMIT 50) UNION ALL (SELECT id,kind,amount::numeric(24,3)::text,NULL::text,debt_after::numeric(24,3)::text,NULL::text,interest_days,created_at FROM public.game_bank_loan_ledger WHERE profile_id=p_id ORDER BY id DESC LIMIT 50)) x ORDER BY created_at DESC,kind,id DESC LIMIT 50) h),'[]'::jsonb)) FROM public.game_profiles p JOIN public.game_bank_accounts a ON a.profile_id=p.id WHERE p.id=p_id;
$$;
CREATE OR REPLACE FUNCTION public.gemu_bank_state(p_token text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE v uuid:=public._gemu_bank_user(p_token);
BEGIN
 PERFORM pg_advisory_xact_lock(691210,1); PERFORM 1 FROM public.game_profiles WHERE id=v FOR UPDATE;
 PERFORM public._gemu_bank_settle(v,(clock_timestamp() AT TIME ZONE 'Asia/Seoul')::date); RETURN public._gemu_bank_snapshot(v);
END $$;
CREATE FUNCTION public.gemu_silver_move(p_token text,p_kind text,p_silver bigint,p_request_id uuid,p_recipient uuid DEFAULT NULL,p_recipient_nickname text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE v uuid:=public._gemu_bank_user(p_token); a public.game_bank_accounts%ROWTYPE; amt numeric; othername text; myname text; bal numeric; day date; old public.game_bank_ledger%ROWTYPE; oldloan public.game_bank_loan_ledger%ROWTYPE; payoff numeric;
BEGIN
 IF p_kind IS NULL OR p_kind NOT IN ('deposit','withdraw','send','loan','repay') OR p_silver IS NULL OR p_silver NOT BETWEEN 1 AND 2147483647999 OR p_request_id IS NULL THEN RAISE EXCEPTION 'BANK_BAD_AMOUNT'; END IF;
 IF (p_kind='send' AND (p_recipient IS NULL OR p_recipient=v)) OR (p_kind<>'send' AND p_recipient IS NOT NULL) THEN RAISE EXCEPTION 'BANK_BAD_RECIPIENT'; END IF;
 PERFORM pg_advisory_xact_lock(691210,1);
 PERFORM id FROM public.game_profiles WHERE id IN (v,p_recipient) ORDER BY id FOR UPDATE;
 day:=(clock_timestamp() AT TIME ZONE 'Asia/Seoul')::date; amt:=p_silver/1000.0;
 PERFORM public._gemu_bank_settle(v,day); SELECT * INTO a FROM public.game_bank_accounts WHERE profile_id=v;
 SELECT * INTO old FROM public.game_bank_ledger WHERE profile_id=v AND request_id=p_request_id;
 IF FOUND THEN IF old.kind<>p_kind OR abs(old.amount)<>amt THEN RAISE EXCEPTION 'BANK_REQUEST_MISMATCH'; END IF; RETURN public._gemu_bank_snapshot(v)||'{"duplicate":true}'::jsonb; END IF;
 SELECT * INTO oldloan FROM public.game_bank_loan_ledger WHERE profile_id=v AND request_id=p_request_id;
 IF FOUND THEN IF oldloan.kind<>p_kind OR abs(oldloan.amount)<>amt THEN RAISE EXCEPTION 'BANK_REQUEST_MISMATCH'; END IF; RETURN public._gemu_bank_snapshot(v)||'{"duplicate":true}'::jsonb; END IF;
 IF p_kind IN ('loan','repay') THEN
  payoff:=a.loan_debt+CASE WHEN a.loan_fraction_ppm>0 THEN .001 ELSE 0 END;
  IF p_kind='loan' THEN IF payoff+amt>1000 THEN RAISE EXCEPTION 'BANK_LOAN_LIMIT'; END IF; PERFORM public._acx_cash_delta(v,p_silver,'은행 대출'); a.loan_debt:=a.loan_debt+amt;
  ELSE IF amt>payoff THEN RAISE EXCEPTION 'BANK_REPAY_LIMIT'; END IF; PERFORM public._acx_cash_delta(v,-p_silver,'은행 대출 상환'); IF amt=payoff THEN a.loan_debt:=0; a.loan_fraction_ppm:=0; ELSE a.loan_debt:=a.loan_debt-amt; END IF; END IF;
  UPDATE public.game_bank_accounts SET loan_debt=a.loan_debt,loan_fraction_ppm=a.loan_fraction_ppm WHERE profile_id=v;
  INSERT INTO public.game_bank_loan_ledger(profile_id,kind,amount,debt_after,request_id) VALUES(v,p_kind,CASE WHEN p_kind='loan' THEN amt ELSE -amt END,a.loan_debt,p_request_id);
 ELSE
  IF p_kind='deposit' THEN PERFORM public._acx_cash_delta(v,-p_silver,'은행 입금'); a.balance:=a.balance+amt;
  ELSE IF a.balance<amt THEN RAISE EXCEPTION 'BANK_NO_BALANCE'; END IF; a.balance:=a.balance-amt;
   IF p_kind='withdraw' THEN PERFORM public._acx_cash_delta(v,p_silver,'은행 출금');
   ELSE SELECT nickname INTO othername FROM public.game_profiles WHERE id=p_recipient AND password_hash IS NOT NULL; IF NOT FOUND OR othername IS DISTINCT FROM p_recipient_nickname THEN RAISE EXCEPTION 'BANK_BAD_RECIPIENT'; END IF;
    SELECT nickname INTO myname FROM public.game_profiles WHERE id=v; PERFORM public._gemu_bank_settle(p_recipient,day);
    UPDATE public.game_bank_accounts SET balance=balance+amt WHERE profile_id=p_recipient RETURNING balance INTO bal;
    INSERT INTO public.game_bank_ledger(profile_id,kind,amount,balance_after,counterparty) VALUES(p_recipient,'receive',amt,bal,myname);
   END IF;
  END IF;
  UPDATE public.game_bank_accounts SET balance=a.balance WHERE profile_id=v;
  INSERT INTO public.game_bank_ledger(profile_id,kind,amount,balance_after,counterparty,request_id) VALUES(v,p_kind,CASE WHEN p_kind='deposit' THEN amt ELSE -amt END,a.balance,othername,p_request_id);
 END IF;
 RETURN public._gemu_bank_snapshot(v);
END $$;
-- 이전 캐시의 정수 코인 RPC도 올바른 단위로 유지.
CREATE OR REPLACE FUNCTION public.gemu_bank_move(p_token text,p_kind text,p_amount bigint,p_request_id uuid,p_recipient uuid DEFAULT NULL,p_recipient_nickname text DEFAULT NULL) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ SELECT public.gemu_silver_move(p_token,p_kind,p_amount*1000,p_request_id,p_recipient,p_recipient_nickname); $$;
CREATE OR REPLACE FUNCTION public.gemu_bank_loan_move(p_token text,p_kind text,p_amount bigint,p_request_id uuid) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ SELECT public.gemu_silver_move(p_token,p_kind,p_amount*1000,p_request_id); $$;
CREATE FUNCTION public.gemu_silver_cash(p_token text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ SELECT jsonb_build_object('cash_silver',public._acx_cash(public._gemu_bank_user(p_token))::text); $$;
REVOKE ALL ON FUNCTION public._acx_cash(uuid),public._acx_cash_delta(uuid,bigint,text),public._gemu_bank_settle(uuid,date),public._gemu_bank_snapshot(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.gemu_silver_move(text,text,bigint,uuid,uuid,text),public.gemu_silver_cash(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gemu_silver_move(text,text,bigint,uuid,uuid,text),public.gemu_silver_cash(text) TO anon,authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
