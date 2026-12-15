# FortiGate 60F Administration: Running a Dental Office Firewall (FortiOS 7.6)

## meta
subject: FortiGate 60F administration on FortiOS 7.6.9 for a dental practice network
minutes: 90
extra_hours: 6
credential: None (this class prepares you for hands-on administration; it is not a Fortinet NSE exam course)
source_note: Written from the FortiOS 7.6.9 Administration Guide and CLI Reference

## description
A working course for the person who has to keep the practice online and the patient data safe. You start from the box on the shelf (a FortiGate 60F running FortiOS 7.6.9) and finish able to administer it, monitor it, configure it and troubleshoot it with a written method instead of guesswork. Every lesson is grounded in Fortinet's own FortiOS 7.6.9 Administration Guide and CLI Reference, and every lesson ends in something you do: a lab on your FortiOS 7.6.9 lab VM, or a read-only review of a production unit.

The course keeps hardware reality in view. The 60F is a 2 GB RAM, entry-level unit, and FortiOS 7.6 removes or limits several features on units like it (proxy-based inspection outside email protocols, ZTNA, explicit proxy, parts of the GUI). Where the lab VM behaves differently from a real 60F, the lesson says so, so you never test something on the VM and assume it will work on the appliance.

The dental setting is the running example: a practice-management server, imaging workstations and sensors, front-desk PCs, VoIP phones, printers, guest Wi-Fi, a second office over IPsec, and two internet providers. Compliance notes point at the HIPAA Security Rule's technical safeguards, but this is a networking course, not legal advice; your compliance officer decides what your risk analysis requires.

## who it is for
A working IT generalist or office technical lead who is responsible for one or more FortiGate 60F firewalls in a dental practice and wants to manage, monitor and configure them without guessing. You should be comfortable with IP addressing and subnetting, DHCP and DNS basics, and a command line. You do not need prior FortiGate experience.

## prerequisites
- Working knowledge of IPv4 addressing, subnet masks and default gateways
- Basic understanding of DHCP, DNS, NAT and TCP/UDP ports
- Comfort using a terminal and a text editor
- Access to a FortiOS 7.6.9 lab VM (for labs) and, optionally, read-only administrator access to a production 60F

## outcomes
- Administer a FortiGate 60F safely: secure management access, least-privilege accounts, change control, backups and rollback
- Design and configure a segmented office network with VLANs, zones, DHCP and DNS that matches how a dental practice actually works
- Build, order and audit firewall policies and NAT so that only intended traffic passes and every decision is logged
- Configure and verify dual-internet failover with SD-WAN health checks
- Apply and tune security profiles and SSL inspection, accounting for the limits of 2 GB RAM hardware
- Build and troubleshoot an IPsec site-to-site tunnel between offices
- Monitor the unit with dashboards, logs, syslog and SNMP, and recognize memory conserve mode before it causes an outage
- Plan and execute a firmware upgrade with a tested rollback
- Diagnose connectivity problems methodically with sniffer, debug flow, session and routing tools
- Produce a written administration runbook for your own offices

## assessment plan
Each lesson has a graded quiz, a discussion post and a hands-on lab or review. A midterm exam covers lessons 1 to 6 and a final exam covers the whole course with weight on lessons 7 to 12. A capstone asks you to produce a runbook and a tested configuration review for your own practice. A certificate of completion is issued when every lesson, discussion and the capstone are done, the final exam is passed at 80% or higher, and the overall grade is 80% or higher.

## grading
Lesson quizzes | 15
Discussions | 15
Labs and capstone | 30
Midterm exam | 15
Final exam | 25

## sources
FortiOS 7.6.9 Administration Guide (Fortinet Document Library, published 2026-11-30) | https://docs.fortinet.com/product/fortigate/7.6
FortiOS 7.6.9 CLI Reference (Fortinet Document Library) | https://docs.fortinet.com/product/fortigate/7.6
