/* gemutest 전용 저장소 네임스페이스
 *
 * gemu(/gemu/)와 gemutest(/gemutest/)는 같은 오리진(leo1109k-7063.github.io)이라
 * localStorage/sessionStorage 를 그대로 쓰면 두 사이트가 같은 키를 나눠 쓰게 된다.
 * (예: gemu 로그인 정보 arcade-profile 을 gemutest 가 읽거나 지울 수 있었음)
 *
 * 그래서 gemutest 의 모든 저장 키는 'gemutest:' 로 시작한다.
 * - 기존 gemu 키는 읽지도 쓰지도 지우지도 않는다.
 * - 이 파일은 일반 스크립트로도, 모듈에서 import 로도 쓸 수 있게 window.GTS 만 정의한다.
 */
(function () {
  if (window.GTS) return;

  var PREFIX = 'gemutest:';

  function prefixed(key) { return PREFIX + String(key); }

  function area(storageName) {
    function raw() {
      try { return window[storageName]; } catch (e) { return null; }
    }
    return {
      getItem: function (key) {
        var s = raw();
        if (!s) return null;
        try { return s.getItem(prefixed(key)); } catch (e) { return null; }
      },
      setItem: function (key, value) {
        var s = raw();
        if (!s) return;
        try { s.setItem(prefixed(key), value); } catch (e) { /* 저장 제한 환경 */ }
      },
      removeItem: function (key) {
        var s = raw();
        if (!s) return;
        try { s.removeItem(prefixed(key)); } catch (e) {}
      },
      // gemutest 네임스페이스에 속한 키만 지운다. gemu 키는 건드리지 않는다.
      clearOwn: function () {
        var s = raw();
        if (!s) return;
        try {
          var out = [];
          for (var i = 0; i < s.length; i++) {
            var k = s.key(i);
            if (k && k.indexOf(PREFIX) === 0) out.push(k);
          }
          out.forEach(function (k) { s.removeItem(k); });
        } catch (e) {}
      }
    };
  }

  window.GTS = {
    prefix: PREFIX,
    key: prefixed,
    local: area('localStorage'),
    session: area('sessionStorage')
  };
})();
