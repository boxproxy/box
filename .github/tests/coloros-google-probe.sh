#!/system/bin/sh
# 在仓库根目录运行 mksh .github/tests/coloros-google-probe.sh. 仅需 yq v4, 不访问网络和系统防火墙.
set -eu
. ./box/scripts/box.google

probe_ready=true
probe_port=9090
probe_yq=yq
probe_curl=mock_dns
fwmark=16777216/16777216
delay=300
warned=false

mock_dns() {
  printf '%s\n' '{"Status":0,"Answer":[
    {"name":"www.google.com.","type":1,"TTL":30,"data":"142.250.1.20"},
    {"name":"www.google.com.","type":1,"TTL":5,"data":"10.0.0.1"},
    {"name":"other.example.","type":1,"TTL":5,"data":"142.250.1.30"},
    {"name":"www.google.com.","type":1,"TTL":5,"data":"0.0.0.0/0"},
    {"name":"www.google.com.","type":28,"TTL":60,"data":"2607:f8b0:4009:811::20"},
    {"name":"www.google.com.","type":28,"TTL":5,"data":"2001::"},
    {"name":"www.google.com.","type":28,"TTL":5,"data":"2607:::bad"}
  ]}'
}

mock_rules() {
  [ "$6" = BOX_GMS_PROBE ] || exit 1
  case "$5" in
    -S) printf '%s\n' '-A BOX_GMS_PROBE -d 142.250.1.10/32 -j MARK --set-xmark 0x1000000/0x1000000' ;;
    -C) return 1 ;;
    -A|-D) printf '%s %s\n' "$5" "$8" ;;
    *) exit 1 ;;
  esac
}

[ "$(google_probe_answers A)" = '30 142.250.1.20' ]
[ "$(google_probe_answers AAAA)" = '60 2607:f8b0:4009:811::20' ]
[ "$(sync_google_probe mock_rules A 32)" = '-A 142.250.1.20/32
-D 142.250.1.10/32' ]
probe_ready=false
[ -z "$(google_probe_answers A)" ]
printf '%s\n' 'Google 检测地址过滤和轮换测试通过.'

# 合成的订阅号和 Parcel, 所有系统命令均在当前 shell 中模拟.
sim=e27a7686b8028cfe
other=1111111111111111
probe_curl=mock_https
probe_ready=true
coloros_google_mobile_cache=true
runtime_iptables_env=$(mktemp)
trap 'unlink "$runtime_iptables_env"' EXIT
firmware=1794045595
getprop() {
  case "$1" in
    ro.build.version.oplusrom) printf '%s\n' V17.0.0 ;;
    ro.build.date.utc) printf '%s\n' "$firmware" ;;
    *) return 1 ;;
  esac
}

timeout() {
  [ "$1" = 3 ] || exit 1
  shift
  case "$*" in
    'am get-current-user') printf '%s\n' "$user" ;;
    'service call isub 30') printf '%s\n' 'Result: Parcel( 00000000 00000001 )' ;;
    'settings get global multi_sim_data_call') printf '%s\n' "$mock_sub" ;;
    'service call iphonesubinfo 10 i32 1 s16 com.android.shell s16 ')
      [ "$scenario" != no_sim ] || return 1
      local length=0000000f
      [ "$scenario" != bad_parcel ] || length=0000000e
      printf '%s\n' 'Result: Parcel(' \
        "0x00000000: 00000000 $length 00320031 00340033" \
        '0x00000010: 00360035 00380037 00300039 00320031' \
        '0x00000020: 00340033 00000035 )'
      ;;
    'settings --user 0 get secure oplus_google_mobile_probe_cache')
      [ "$scenario" != read_error ] || return 1
      printf '%s\n' "$cache" ;;
    'settings --user 0 delete secure oplus_google_mobile_probe_cache')
      writes=$((writes + 1))
      [ "$scenario" != write_error ] || return 1
      [ "$scenario" != ignored_write ] || return 0
      cache=null ;;
    'settings --user 0 put secure oplus_google_mobile_probe_cache '*)
      writes=$((writes + 1))
      cache=$7 ;;
    *) exit 1 ;;
  esac
}

mock_https() {
  case "$scenario" in
    timeout) return 28 ;;
    tls_error) return 60 ;;
    redirect) printf '302 142.250.1.20'; return ;;
    wrong_address) printf '204 142.250.1.21'; return ;;
  esac
  printf '204 142.250.1.20'
}

ss() { [ "$scenario" = stopped ] || printf 'LISTEN 0 5 127.0.0.1:9090 *:* mihomo\n'; }
iptables() {
  [ "$5" = -C ] || exit 1
  case "$6" in
    OUTPUT) [ "$scenario" != detached ] ;;
    BOX_LOCAL)
      case "${12}" in
        0) [ "$scenario" != missing_root ] ;;
        1000) [ "$scenario" != missing_jump ] ;;
        *) exit 1 ;;
      esac ;;
    BOX_GMS_PROBE)
      [ "$8" = 142.250.1.20/32 ] || return 1
      case "$scenario" in
        switched) mock_sub=2 ;;
        user_changed) user=10 ;;
        concurrent) cache="$sim=S" ;;
        reloaded) printf 'google_probe_id="0"\n' >"$runtime_iptables_env" ;;
      esac ;;
    *) exit 1 ;;
  esac
}
log() { logged=true; }

check_cache() {
  local scenario="$1" cache="$2" user=0 mock_sub=1 writes=0 logged=false
  printf 'google_probe_id="%s"\n' "$$" >"$runtime_iptables_env"
  repair_google_mobile_cache || :
  if [ "$cache" != "$3" ] || [ "$writes" != "$4" ] || [ "$logged" != "$5" ]; then
    printf '缓存测试失败 %s\n' "$scenario" >&2
    exit 1
  fi
  printf 'ok %s\n' "$scenario"
}

check_cache current "$sim=F" null 1 true
check_cache dual "$other=F;$sim=F" "$other=F" 1 true
check_cache preserve "$sim=F;$other=S" "$other=S" 1 true
check_cache success "$sim=S;$other=F" "$sim=S;$other=F" 0 false
check_cache empty null null 0 false
check_cache duplicate "$sim=F;$sim=S" "$sim=F;$sim=S" 0 false
check_cache malformed "$sim=F;unknown" "$sim=F;unknown" 0 false
check_cache concurrent "$sim=F" "$sim=S" 0 false
check_cache write_error "$sim=F" "$sim=F" 1 false
check_cache ignored_write "$sim=F" "$sim=F" 1 false
for case_name in no_sim bad_parcel read_error timeout tls_error redirect wrong_address stopped \
                 detached missing_root missing_jump switched user_changed reloaded; do
  check_cache "$case_name" "$sim=F" "$sim=F" 0 false
done

# DNS 的 TTL 可以超过 60 秒. 确保首次失败能快速重查, 连续失败不持续唤醒.
attempts=0
repair_google_mobile_cache() { attempts=$((attempts + 1)); [ "$attempts" -gt 2 ]; }
cache_due=0
cache_retry=false
check_delay() {
  SECONDS=$1
  deadline=$((SECONDS + $2))
  schedule_google_mobile_cache
  [ "$deadline" -eq "$3" ] && [ "$attempts" -eq "$4" ] || exit 1
  printf 'ok %s\n' "$5"
}
coloros_google_mobile_cache=false
check_delay 0 190 190 0 disabled
coloros_google_mobile_cache=true
firmware=0
check_delay 0 190 190 0 unverified_firmware
firmware=1794045595
probe_ready=false
check_delay 0 190 190 0 offline
probe_ready=true
check_delay 0 190 10 1 first_retry
check_delay 10 190 70 2 repeated_failure
check_delay 11 2 13 2 earlier_dns_refresh
check_delay 20 190 70 2 pending_retry
check_delay 70 190 130 3 recovered
