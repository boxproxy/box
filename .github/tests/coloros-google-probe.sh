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
