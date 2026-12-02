# CR8806 DNS failover candidate
HOLD MERGE. No live integration yet.
Run sh inventory.sh on CR8806; return output before selecting the dnsmasq adapter. It does not change UCI, flash or services.
Run sh test-state.sh for transition tests. render-resolvers.sh renders the primary or fallback resolver file to stdout only.
watch.sh accepts two executable adapters: probe (real DNS response, fresh name, known valid answer, bounded timeout) and apply (atomic update of dedicated resolver file). Do not point apply at WAN-owned resolv.conf.auto. A separate supervisor must restore fallback even if watch is SIGKILLed. No production adapter or supervisor is included: the firmware's actual dnsmasq ownership, reload semantics, local DNS and IPv6 must be established first.
Test with TX3 disabled/unplugged, Blocky stopped, watchdog killed, router reboot, DNS upstream outage and recovery. Verify local names and DHCP unchanged. Do not advertise TX3 to LAN clients. No flash writes during polling.
