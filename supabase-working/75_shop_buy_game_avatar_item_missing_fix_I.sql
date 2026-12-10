-- 75 / 상점 꾸미기 아이템 구매 함수 누락 보완.
-- 증상: shop.html(계정 상점)에서 아이템 구매 시
--   ERROR: function public.buy_game_avatar_item(uuid, text) does not exist
-- 원인: 61·67번 SQL의 역할별 래퍼(buy_game_avatar_item_dev_20261209 / _roles_20261210)가
--       공통 구매 함수 public.buy_game_avatar_item(uuid,text)를 호출하는데,
--       이 함수의 원본 정의가 공개 저장소에 포함되지 않은 초기 스키마(01·02 계열)에 있어
--       새로 구축한 DB에는 존재하지 않는다. (운영 DB에는 원본이 있음)
-- 조치: 01~69번 SQL은 수정하지 않고, 공개된 스키마(game_avatar_catalog / game_avatar_owned /
--       game_profiles.coins / coin_transactions / game_level_from_xp)와
--       get_game_shop 의 규칙(가격 0 아이템 자동 지급, min_level 잠금, developer/tester 등급 전용)에 맞춰
--       동일 계약(returns jsonb {ok, coins, message})의 함수를 복원한다.
-- 안전장치: developer/tester 등급은 이 함수로 구매 불가(래퍼의 역할 검사 우회 방지),
--          이미 보유한 아이템은 코인을 다시 차감하지 않는다(멱등), 잔액 부족 시 아무 것도 바꾸지 않는다.
BEGIN;
SELECT pg_advisory_xact_lock(691210,1);

CREATE OR REPLACE FUNCTION public.buy_game_avatar_item(p_profile_id uuid, p_item_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public
AS $$
DECLARE c public.game_avatar_catalog%ROWTYPE; v_xp integer; v_level integer; v_coins integer; v_owned boolean;
BEGIN
 IF p_profile_id IS NULL OR p_item_id IS NULL THEN RAISE EXCEPTION 'SHOP_BAD_REQUEST'; END IF;
 SELECT coins, coalesce(xp,0) INTO v_coins, v_xp FROM public.game_profiles WHERE id=p_profile_id FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('ok',false,'message','계정을 찾을 수 없습니다.'); END IF;
 SELECT * INTO c FROM public.game_avatar_catalog WHERE id=p_item_id AND active;
 IF NOT FOUND THEN RETURN jsonb_build_object('ok',false,'message','판매 중이 아닙니다'); END IF;
 IF c.rarity IN ('developer','tester') THEN RETURN jsonb_build_object('ok',false,'message','이 아이템은 구매할 수 없습니다'); END IF;
 SELECT EXISTS(SELECT 1 FROM public.game_avatar_owned WHERE profile_id=p_profile_id AND item_id=p_item_id) INTO v_owned;
 IF v_owned THEN RETURN jsonb_build_object('ok',true,'coins',v_coins); END IF;
 v_level:=public.game_level_from_xp(v_xp);
 IF coalesce(c.min_level,1)>v_level THEN RETURN jsonb_build_object('ok',false,'message','레벨이 부족합니다 (필요 레벨 '||c.min_level||')'); END IF;
 IF coalesce(c.price,0)>0 AND v_coins<c.price THEN RETURN jsonb_build_object('ok',false,'message','코인 부족'); END IF;
 INSERT INTO public.game_avatar_owned(profile_id,item_id) VALUES(p_profile_id,p_item_id) ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RETURN jsonb_build_object('ok',true,'coins',v_coins); END IF;
 IF coalesce(c.price,0)>0 THEN
  UPDATE public.game_profiles SET coins=coins-c.price WHERE id=p_profile_id RETURNING coins INTO v_coins;
  INSERT INTO public.coin_transactions(profile_id,amount,reason) VALUES(p_profile_id,-c.price,'상점 구매: '||c.name);
 END IF;
 RETURN jsonb_build_object('ok',true,'coins',v_coins);
END $$;

REVOKE ALL ON FUNCTION public.buy_game_avatar_item(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.buy_game_avatar_item(uuid,text) TO anon,authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
