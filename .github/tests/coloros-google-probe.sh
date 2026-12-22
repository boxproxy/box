#!/system/bin/sh
# 在仓库根目录运行 mksh .github/tests/coloros-google-probe.sh. 需要 busybox 和 yq v4, 不访问网络和系统防火墙.
set -eu
. ./box/scripts/box.google

# 用仓库里的重启分支和配置处理函数, 只替换核心进程与防火墙命令.
stop_box() { : >"$uid_list"; }
start_box() {
  sleep 0.1
  printf '10123\n' >"$uid_list"
  prepare_mihomo
}
(
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  scripts_dir=$tmp box_run_state=$tmp bin_dir=$tmp
  mihomo_config=$tmp/config.yaml uid_list=$tmp/uids system_packages_file=$tmp/packages
  bin_name=mihomo network_mode=tproxy proxy_mode=whitelist performance_mode=false
  coloros_google_probe=true proxy_tcp=true tproxy_port=9898 redir_port=9797
  packages_list=(com.android.vending)
  printf 'com.oplus.battery 1000 0\n' >"$system_packages_file"
  printf 'dns:\n  enhanced-mode: fake-ip\n' >"$mihomo_config"
  sed -n '/^setup_coloros_google_probe() {/,/^}/p; /^uid_list_has_entries() {/,/^}/p' box/scripts/box.iptables >"$tmp/functions"
  # shellcheck source=box/scripts/box.iptables
  . "$tmp/functions"
  log() { :; }
  dns_should_use_mihomo_forward() { return 0; }
  dns_udp_enabled() { return 0; }
  ensure_chain() { :; }
  ensure_rule_append() { printf '%s\n' "$*" >>"$tmp/rules"; }
  mock_iptables() {
    [ "$1" = renew ] || return 0
    setup_coloros_google_probe
  }
  sed -n "
    /^sed_file_if_changed() {/,/^}/p
    /^prepare_mihomo() {/,/^}/p
    /^  restart)/,/^    ;;$/ {
      /^  restart)/d
      /^    ;;$/d
      s|\"\${scripts_dir}/box.iptables\"|mock_iptables|g
      s|\$scripts_dir/box.tool webroot|:|g
      p
    }" box/scripts/box.service >"$tmp/restart"
  # shellcheck source=box/scripts/box.service
  . "$tmp/restart"
  grep -qx 'mangle BOX_LOCAL -p tcp -m owner --uid-owner 1000 -m multiport --dports 80,443 -j BOX_GMS_PROBE' "$tmp/rules"
  printf 'dns:\n  enhanced-mode: "redir-host"\n' >"$mihomo_config"
  mock_iptables renew
  [ "$(wc -l <"$tmp/rules")" -eq 2 ]
  printf 'ok first_restart_and_quoted_dns\n'
  coloros_google_probe=false
  mock_iptables renew
  coloros_google_probe=true
  printf 'dns:\n  enhanced-mode: fake-ip\n' >"$mihomo_config"
  mock_iptables renew
  printf 'dns:\n  enhanced-mode: redir-host\n' >"$mihomo_config"
  stop_box
  mock_iptables renew
  [ "$(wc -l <"$tmp/rules")" -eq 2 ]
  printf 'ok disabled_fakeip_and_empty_whitelist\n'
  printf 'dns:\n  enhanced-mode: "fake-ip"\n' >"$mihomo_config"
  start_box
  mock_iptables renew
  [ "$(wc -l <"$tmp/rules")" -eq 3 ]
  printf 'ok quoted_fake_ip_conversion\n'
)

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

[ "$(google_probe_answers A 0)" = '30 142.250.1.20' ]
[ "$(google_probe_answers AAAA 0)" = '60 2607:f8b0:4009:811::20' ]
[ "$(sync_google_probe mock_rules A 32)" = '-A 142.250.1.20/32
-D 142.250.1.10/32' ]
probe_ready=false
[ -z "$(google_probe_answers A 0)" ]
printf 'ok address_filter_and_rotation\n'

# AAAA 超时不能清掉有效记录, 成功返回空答案则应立即清理.
check_refresh() {
  probe_ready=true probe_curl=mock_refresh delay=300 dns_retry_at=300
  last_a="" last_aaaa="" deleted="" status=ok
  mock_refresh() {
    case "$*" in *type=A) mock_dns; return ;; esac
    case "$status" in
      ok) printf '%s\n' '{"Status":0,"Answer":[{"name":"www.google.com.","type":28,"TTL":60,"data":"2607:f8b0::1"},{"name":"www.google.com.","type":28,"TTL":5,"data":"2607:f8b0::2"}]}' ;;
      timeout) return 28 ;;
      servfail) printf '%s\n' '{"Status":2}' ;;
      invalid) printf '{' ;;
      empty) printf '%s\n' '{"Status":0,"Answer":[]}' ;;
    esac
  }
  mock_ipv6() {
    case "$5" in
      -S) printf '%s\n' '-A BOX_GMS_PROBE -d 2607:f8b0::1/128' '-A BOX_GMS_PROBE -d 2607:f8b0::2/128' ;;
      -C) return 0 ;;
      -D) deleted="$deleted $8" ;;
      *) exit 1 ;;
    esac
  }
  SECONDS=0
  sync_google_probe mock_ipv6 AAAA 128
  for status in timeout servfail invalid; do
    SECONDS=10 delay=300 deleted=
    sync_google_probe mock_rules A 32 >/dev/null
    sync_google_probe mock_ipv6 AAAA 128
    [ "$deleted" = ' 2607:f8b0::2/128' ] && [ "$delay" -le 15 ] || exit 1
    printf 'ok aaaa_%s\n' "$status"
  done
  SECONDS=60 deleted=
  sync_google_probe mock_ipv6 AAAA 128
  [ "$deleted" = ' 2607:f8b0::1/128 2607:f8b0::2/128' ]
  status=ok
  sync_google_probe mock_ipv6 AAAA 128
  status=empty deleted=
  sync_google_probe mock_ipv6 AAAA 128
  [ "$deleted" = ' 2607:f8b0::1/128 2607:f8b0::2/128' ]
  printf 'ok dns_expired_and_empty\n'
  # IPv4 的失败不能沿用上一轮 AAAA 的过期时间.
  probe_ready=false delay=300 dns_retry_at=300 SECONDS=35
  mock_ipv4() {
    case "$5" in
      -S) printf '%s\n' '-A BOX_GMS_PROBE -d 142.250.1.20/32' ;;
      -C) return 0 ;;
      -D) exit 1 ;;
    esac
  }
  sync_google_probe mock_ipv4 A 32
  [ "$dns_retry_at" -eq 40 ] && [ "$delay" -le 5 ] || exit 1
  printf 'ok a_keeps_original_expiry\n'
}
check_refresh
