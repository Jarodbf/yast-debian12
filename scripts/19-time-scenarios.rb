# Date and time scenarios (Debian 12): YaST configures systemd-timesyncd (NTP)
# and the time zone / hardware clock with timedatectl, through the YaST modules
# without UI (NtpClient, Timezone) and checks the real system state.
#
#   ruby 19-time-scenarios.rb <scenario>
#
# Scenarios, in order:
#   save      saves the current state (time zone, hardware clock, NTP) to /root/time-state
#   read      YaST reads the Debian default configuration (no server: Debian pool)
#   servers   two servers written in the YaST drop-in, timesyncd restarted and synchronized
#   static    "Static": the DHCP servers are dropped (empty NTP= first)
#   test      server test: a real pool answers, a blackhole address does not
#   manual    "Only manually": timesyncd disabled and stopped
#   sync-once clock set 1 hour wrong, then set again from one SNTP answer
#   boot      "Now and on boot": timesyncd enabled, running and synchronized again
#   timezone  time zone changed with YaST, then back
#   rtc       hardware clock in local time, then back to UTC
#   settime   date and time set by hand (2 hours ahead), then synchronized again
#   restore   back to the saved state (YaST drop-in removed)
require "yast"
require "json"
require "fileutils"
require "time"

Yast.import "NtpClient"
Yast.import "Timezone"
Yast.import "Progress"

STATE = "/root/time-state.json".freeze
DROPIN = "/etc/systemd/timesyncd.conf.d/50-yast.conf".freeze
SERVERS = ["0.debian.pool.ntp.org", "1.debian.pool.ntp.org"].freeze
$failed = false

def check(ok, label)
  puts "#{ok ? "PASS" : "FAIL"}  #{label}"
  $failed = true unless ok
end

def sh(cmd)
  `#{cmd} 2>&1`
end

def wait_for(seconds = 60)
  seconds.times do
    return true if yield

    sleep 1
  end
  false
end

def timedate(prop)
  sh("timedatectl show -p #{prop} --value").strip
end

def synchronized?
  timedate("NTPSynchronized") == "yes"
end

def ntp_client
  Yast::Progress.set(false)
  client = Yast::NtpClientClass.new
  client.main
  client.Read or abort "NtpClient.Read failed"
  client
end

def write_ntp(client)
  client.modified = true
  client.Write or abort "NtpClient.Write failed"
end

def timezone_module
  Yast::Timezone.main
  Yast::Timezone.Read
  Yast::Timezone
end

def adjtime_mode
  File.readlines("/etc/adjtime")[2].to_s.strip
end

case ARGV.first
when "save"
  state = {
    "timezone" => timedate("Timezone"),
    "local_rtc" => timedate("LocalRTC"),
    "ntp" => timedate("NTP"),
    "dropin" => File.exist?(DROPIN) ? File.read(DROPIN) : nil
  }
  File.write(STATE, JSON.pretty_generate(state))
  puts JSON.pretty_generate(state)
when "read"
  FileUtils.rm_f(DROPIN)
  client = ntp_client
  check(client.service_name == "systemd-timesyncd", "service: systemd-timesyncd")
  check(client.GetUsedNtpServers.empty?, "no server configured (Debian fallback pool)")
  check(client.ntp_policy == "auto", "dynamic policy by default")
  check(client.run_service == (sh("systemctl is-enabled systemd-timesyncd").strip == "enabled"),
    "service state read")
  check(!File.exist?("/etc/chrony"), "chrony not installed")
when "servers"
  client = ntp_client
  client.ntp_conf.clear_sources
  SERVERS.each { |s| client.ntp_conf.add_pool(s) }
  client.ntp_policy = "auto"
  client.run_service = true
  write_ntp(client)
  text = File.read(DROPIN)
  check(text.include?("NTP=#{SERVERS.join(" ")}") && !text.match?(/^NTP=$/), "drop-in written (dynamic)")
  check(format("%o", File.stat(DROPIN).mode & 0o777) == "644", "drop-in mode 0644")
  check(sh("systemctl is-active systemd-timesyncd").strip == "active", "timesyncd active")
  servers = sh("timedatectl show-timesync -p SystemNTPServers --value").split
  check(servers == SERVERS, "timesyncd uses the YaST servers (#{servers.join(" ")})")
  check(wait_for(90) { synchronized? }, "clock synchronized")
  check(ntp_client.GetUsedNtpServers == SERVERS, "servers read back")
when "static"
  client = ntp_client
  client.ntp_policy = ""
  write_ntp(client)
  check(File.read(DROPIN).include?("NTP=\nNTP=#{SERVERS.join(" ")}"), "drop-in written (static)")
  check(ntp_client.ntp_policy == "", "static policy read back")
  servers = sh("timedatectl show-timesync -p SystemNTPServers --value").split
  check(servers == SERVERS, "timesyncd still uses the YaST servers")
when "test"
  client = ntp_client
  check(client.TestNtpServer("0.debian.pool.ntp.org", :no_ui), "real pool answers")
  # 192.0.2.0/24: documentation network, never answers
  started = Time.now
  check(!client.TestNtpServer("192.0.2.1", :no_ui), "blackhole address does not answer")
  check(Time.now - started < 30, "test gives up in less than 30 s")
  check(!client.TestNtpServer("no-such-host.invalid", :no_ui), "unknown name does not answer")
when "manual"
  client = ntp_client
  client.run_service = false
  write_ntp(client)
  check(sh("systemctl is-enabled systemd-timesyncd").strip == "disabled", "timesyncd disabled")
  check(wait_for(10) { sh("systemctl is-active systemd-timesyncd").strip == "inactive" }, "timesyncd stopped")
  check(timedate("NTP") == "no", "timedatectl: NTP off")
  check(ntp_client.run_service == false, "read back as manual")
when "sync-once"
  check(timedate("NTP") == "no", "NTP off (run after manual)")
  sh("date --set='-1 hour'")
  wrong = Time.now.to_i
  client = ntp_client
  code = client.sync_once("0.debian.pool.ntp.org")
  check(code.zero?, "sync_once exit code 0")
  check((Time.now.to_i - wrong - 3600).abs < 10, "clock set back by about one hour")
  offset = sh("ruby -e 'require \"yast\"; require \"y2ntp_client/sntp\"; p Y2NtpClient::Sntp.offset(\"1.debian.pool.ntp.org\")'").to_f
  check(offset.abs < 1, "clock right within 1 s (offset #{offset.round(3)} s)")
when "boot"
  client = ntp_client
  client.run_service = true
  write_ntp(client)
  check(sh("systemctl is-enabled systemd-timesyncd").strip == "enabled", "timesyncd enabled")
  check(sh("systemctl is-active systemd-timesyncd").strip == "active", "timesyncd active")
  check(timedate("NTP") == "yes", "timedatectl: NTP on")
  check(wait_for(90) { synchronized? }, "clock synchronized")
when "timezone"
  original = timedate("Timezone")
  tz = timezone_module
  check(tz.timezone == original, "time zone read: #{tz.timezone}")
  tz.Set("America/New_York", true)
  tz.Save
  check(timedate("Timezone") == "America/New_York", "timedatectl: America/New_York")
  check(File.readlink("/etc/localtime").end_with?("America/New_York"), "/etc/localtime link")
  # systemd does not write /etc/timezone (Debian's tzdata does): YaST updates it when present
  check(!File.exist?("/etc/timezone") || File.read("/etc/timezone") == "America/New_York\n",
    "/etc/timezone follows (when present)")
  check(sh("date +%Z").strip.match?(/E[SD]T/), "local time in EST/EDT")
  check(!File.exist?("/etc/sysconfig/clock"), "no /etc/sysconfig/clock")
  tz = timezone_module
  check(tz.timezone == "America/New_York", "read back")
  tz.Set(original, true)
  tz.Save
  check(timedate("Timezone") == original, "back to #{original}")
  check(!File.exist?("/etc/timezone") || File.read("/etc/timezone") == "#{original}\n",
    "/etc/timezone back to #{original}")
when "rtc"
  tz = timezone_module
  check(tz.hwclock == "-u", "hardware clock in UTC")
  tz.hwclock = "--localtime"
  tz.Save
  check(adjtime_mode == "LOCAL", "/etc/adjtime: LOCAL")
  check(timedate("LocalRTC") == "yes", "timedatectl: RTC in local time")
  check(timezone_module.hwclock == "--localtime", "read back as local time")
  tz = timezone_module
  tz.hwclock = "-u"
  tz.Save
  check(adjtime_mode == "UTC", "/etc/adjtime: UTC again")
  check(timedate("LocalRTC") == "no", "timedatectl: RTC in UTC")
when "settime"
  sh("timedatectl set-ntp false")
  check(wait_for(10) { sh("systemctl is-active systemd-timesyncd").strip == "inactive" }, "synchronization stopped")
  tz = timezone_module
  target = Time.now + 7200
  tz.SetTime(target.year.to_s, target.month.to_s, target.day.to_s,
    target.hour.to_s, target.min.to_s, target.sec.to_s)
  check((Time.now - target).abs < 10, "system clock 2 hours ahead")
  rtc = Time.parse(sh("hwclock --get"))
  check((rtc - target).abs < 10, "hardware clock 2 hours ahead")
  sh("timedatectl set-ntp true")
  check(wait_for(90) { synchronized? && (Time.now - target).abs > 3000 }, "clock synchronized again")
  sh("hwclock --systohc")
  check((Time.parse(sh("hwclock --get")) - Time.now).abs < 10, "hardware clock right again")
when "restore"
  state = JSON.parse(File.read(STATE))
  if state["dropin"]
    File.write(DROPIN, state["dropin"])
  else
    FileUtils.rm_f(DROPIN)
  end
  sh("timedatectl set-timezone #{state["timezone"]}")
  sh("timedatectl set-local-rtc #{state["local_rtc"] == "yes" ? 1 : 0}")
  sh("timedatectl set-ntp #{state["ntp"] == "yes"}")
  sh("systemctl try-restart systemd-timesyncd")
  check(timedate("Timezone") == state["timezone"], "time zone #{state["timezone"]}")
  check(timedate("LocalRTC") == state["local_rtc"], "RTC in local time: #{state["local_rtc"]}")
  check(timedate("NTP") == state["ntp"], "NTP: #{state["ntp"]}")
  check(File.exist?(DROPIN) == !state["dropin"].nil?, "YaST drop-in as before")
  check(state["ntp"] != "yes" || wait_for(90) { synchronized? }, "clock synchronized")
else
  abort "usage: #{$PROGRAM_NAME} save|read|servers|static|test|manual|sync-once|boot|timezone|rtc|settime|restore"
end
exit($failed ? 1 : 0)
