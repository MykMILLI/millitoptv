# Meet the 60F: first access, first-day setup and what 2 GB of RAM means
unit: Unit 1: The box and the front door

## Objectives
1. Log in to a new or factory-reset 60F, complete the forced password change, and verify the unit's identity, firmware and memory from the CLI.
2. Analyze how the 2 GB RAM hardware class changes which FortiOS 7.6 features you can design around.
3. Apply the FortiOS CLI conventions (config, edit, set, next, end, show, get, diagnose, execute) to read and change a configuration without losing work.
4. Evaluate a first-day setup checklist and decide what must be finished before the unit carries patient traffic.

## Materials
- FortiOS 7.6.9 lab VM with console or SSH access
- A management computer with a static address in 192.168.1.0/24 (for a real unit)
- The FortiOS 7.6.9 Administration Guide, "Getting started" and "Using the CLI"
- A text file for your own notes (the start of your runbook)

## Sequence
Opening review of the office network and what the 60F protects | 10 | Walk through the dental practice diagram: WAN, internal network, imaging, phones, guest. Name what breaks if the firewall is down.
Lecture and demonstration: first login and CLI conventions | 30 | Follow the Notes: default address, forced password change, get system status, config/edit/set/next/end.
Lab: log in, record identity and memory, make one safe change | 30 | Do the homework steps on the lab VM.
Hardware reality: the 2 GB RAM discussion | 15 | Read the release-limit tables in the guide and mark which of your planned features survive.
Wrap-up and runbook entry | 5 | Write the first page of your runbook: unit identity, firmware, access method.

## Formative
Without looking, state the default management address and the default administrator login | Start of lesson 2
Run get system status and diagnose hardware sysinfo conserve and say what each line tells you | During the lab
Name two features you cannot use on a 2 GB RAM unit | End of lesson

## Task
Complete the lab: log in to the lab VM, record the unit identity, firmware, maturity tag and memory figures, set a hostname, back the configuration up, and write the first page of the runbook.

## Rubric
Identity and memory evidence | The record shows hostname, serial, firmware build and maturity tag, total RAM and memory thresholds, each with the command that produced it | The record shows firmware and RAM with the commands used | The record shows some values without the commands or with one value wrong | No verifiable record
CLI discipline | Every change is made in a config block closed with end, verified with show, and an abort or unset is used correctly at least once | Changes are made and verified with show | Changes are made but not verified | Changes left half-entered or unverified
2 GB RAM analysis | Lists at least four unavailable features from the guide and says which of the practice's plans each one affects | Lists two or three unavailable features | Lists one feature without relating it to the practice | No analysis
First-day checklist | A checklist that orders password, firmware, registration, backup and policy review with a reason for each | A checklist with the main steps | A checklist missing backup or password steps | No checklist

## Evidence
1 | The recorded output of get system status and the password-change screen shot or notes
2 | The 2 GB RAM analysis table and the quiz questions on supported features
3 | The lab's config blocks, each closed and verified with show, plus quiz questions on CLI syntax
4 | The first-day checklist and the discussion post defending its order

## Notes
### Session plan: from the box to a recorded baseline

Start the session with the practice diagram, because everything in this course is judged against it. The 60F sits between the internet providers and the office. If it is down, the practice-management server is unreachable from the front desk only if it is on the far side; the phones and card terminals lose their path out; the second office loses its tunnel. Name those dependencies before touching the box.

### 1. Default access (the Administration Guide, "Getting started")

A new FortiGate has one administrator named admin with a blank password. The management computer needs an address in 192.168.1.0/24, and the GUI answers at https://192.168.1.99 on the management or internal interface. On entry-level units like the 60F a DHCP server is also running on the internal interface by default: range 192.168.1.110 to 192.168.1.210, mask 255.255.255.0, gateway and DNS 192.168.1.99, lease 7 days. That means a laptop set to automatic addressing will usually work too.

Log in as admin with an empty password. Starting in FortiOS 7.6.5 the password policy is enabled and enforced, so a Change Password dialog appears and the new password must have at least one uppercase letter, one lowercase letter, one special character, one digit and a minimum length of 12. After the change you log in again with the new password.

Recent models then run a registration flow ("Detecting internet access for device registration"). The WAN port defaults to DHCP, so plug it into an upstream router or modem that hands out an address. On 7.6.7 and later, models with the newest BIOS allow seven days to configure the unit before registering it. If the WAN needs a static address, the guide gives the CLI form:

```
config system interface
    edit <interface>
        set mode static
        set ip <address> <netmask>
    next
end
config router static
    edit 0
        set gateway <gateway IP>
        set device <interface>
    next
end
```

The practice rule: register the unit and its service contract under the practice's own FortiCloud account, with at least two people who can recover that account, before it is installed. A firewall nobody can renew or get firmware for is a liability.

### 2. Who am I talking to? Record the baseline

In the CLI (console cable, SSH, or the GUI's CLI console) run:

```
get system status
diagnose hardware sysinfo conserve
get system performance status
```

get system status shows the version with build number (and the Mature or Feature tag in the GUI's System Information widget), serial number, hostname, operation mode, and licence information. diagnose hardware sysinfo conserve shows total RAM, memory used and the three thresholds. The guide's own example output looks like this (a different model, shown for the layout only):

```
memory conserve mode: on
total RAM: 997 MB
memory used: 735 MB 73% of total RAM
memory used threshold red: 877 MB 88% of total RAM
memory used threshold green: 817 MB 82% of total RAM
```

On a real 60F, expect total RAM around 2000 MB. If it is, you are on the 2 GB hardware class described next. Paste these outputs into the runbook with the date.

### 3. The 2 GB RAM class

The guide states that FortiGate/FortiWiFi 40F and 60F series (and the Rugged 60F, 2 GB versions) are the models affected. Walk through what that means, using the guide's lists:

- Not supported on 2 GB models from 7.6: ZTNA objects and functionality, proxy-based inspection in firewall policies and UTM profiles except for email protocols, explicit and transparent proxies, layer-7 virtual server load balancing, and the proxy-only profiles (Video Filter, Inline CASB, ICAP, Web Application Firewall, SSH Filter, WAN optimization).
- Brought back in 7.6.5: proxy-based inspection for SMTP(S), POP3(S), IMAP(S) and NNTP.
- GUI pages removed on these units: Physical Topology, Logical Topology and Security Rating, and the gui-rest-api-cache setting.
- On upgrade, policies that used unsupported proxy features are converted to flow mode and the proxy-only settings are removed. Read the release notes and back up first; review every policy afterwards.

The lab VM does not have this limit. Anything you learn there about a proxy-only feature must be checked against this list before you plan to use it on a 60F.

### 4. CLI conventions you will use all course

- config <path> opens a table; edit <name> selects or creates an entry; set <field> <value> changes a field; next saves the entry and returns to the table; end saves and leaves the config block. abort leaves without saving.
- show prints the non-default configuration of the current object. show full-configuration prints everything, defaults included.
- get prints status and settings. diagnose is for diagnostics and debug. execute runs actions: ping, traceroute, backup, reboot and so on.
- ? lists the options at the current position, and Tab completes names.
- unset <field> returns a field to its default. append adds a value to a list field such as allowaccess without removing the existing values.

Worked example, in the lab: set a hostname and read it back.

```
config system global
    set hostname DENTAL-LAB-60F
end
get system status | grep Hostname
```

Then show the interface table once: show system interface. You will edit it in lesson 3.

### 5. First-day checklist (discuss, then reorder it)

1. Change the admin password and write it in the practice's password manager.
2. Verify firmware against the release notes for 7.6.9 and the maturity tag.
3. Register the unit and service contract.
4. Back up the configuration in encrypted form (lesson 2 covers how).
5. Review default policies and the default DHCP server before connecting patient devices.
6. Record the baseline above.

Ask the group which item, if skipped, hurts most at 7 a.m. on a Monday, and why. There is no single answer; the discussion is the point.

### 6. Common mistakes

- Plugging the management computer into the WAN port and wondering why 192.168.1.99 does not answer.
- Leaving the default DHCP range running after changing the internal subnet.
- Assuming the lab VM and the 60F have the same feature set.
- Editing a config block, forgetting end, and walking away.

## Reading
### What a 60F is, and what it is not

A FortiGate is a firewall that also does routing, switching, VPN, web and application filtering, intrusion prevention and logging, all on one operating system called FortiOS. The 60F is a small-office model, built for a small office or branch. It has a handful of gigabit Ethernet ports, two WAN ports (wan1 and wan2) with DHCP by default, a DMZ port and a built-in hardware switch for the internal ports; confirm the exact port names on your unit. The Administration Guide lists the 60F among the entry-level models, and says that on those models a DHCP server runs on the internal interface by default.

For a dental practice that is usually enough hardware, but it is not generous hardware. The unit has 2 GB of memory, and the 7.6 guide treats that as a hardware class with its own list of exceptions. Understanding that list is the first piece of professional judgement the job asks of you: you are not only learning what FortiOS can do, you are learning what this particular box can do.

### The first login

A factory-fresh FortiGate has an administrator account called admin with no password. This is deliberate, because someone has to get in the first time, and it is why the first login must be handled with care. You connect a computer to the management port (on models without a dedicated management port, one of the internal ports), give it an address in 192.168.1.0/24, and browse to https://192.168.1.99. Both the address and the account are the same on every unit, so any attacker who can reach an unconfigured unit can log in. Never put a new unit on a live network until the password is changed.

From FortiOS 7.6.5 the guide says the password policy is enabled and enforced: at least 12 characters with an uppercase letter, a lowercase letter, a special character and a number. The first login therefore forces the change. The guide's advice on passwords is practical: avoid obvious words such as the practice name, use a long phrase, change it regularly, never vary an old password by adding a digit, and make sure at least two people can recover it, or keep two different administrator logins. In a practice, "two people can recover it" means the password lives in a shared password manager with an owner and a deputy, not in one person's head.

### Registration and the setup period

A FortiGate that is not registered cannot receive FortiGuard updates or support. Recent models detect internet access when you first log in and walk you through registering to FortiCare; if the WAN port is on DHCP and the upstream device provides a lease, this is automatic. If not, you set a static address and gateway, using either the GUI or the CLI blocks in the Notes. On models with the latest BIOS running 7.6.7 or later, the guide describes a seven-day period in which you can configure the unit before you must register it. That is useful for staging a unit at your desk before it goes to the office, but it is not a reason to leave it unregistered.

### Reading the box: the CLI

The GUI is good for looking around and for guided tasks. The CLI is the language of the platform. Everything in the GUI is a view of the same configuration tree, and a great deal of day-to-day diagnosis is only possible in the CLI. Five verbs cover almost everything.

config opens a table of the configuration, for example config system interface. edit selects an entry in that table, creating it if it does not exist. set changes a field. next saves the entry and returns you to the table. end saves and leaves the block. If you type a mistake you can abort instead of end and nothing is saved. This is a safer habit than it sounds: a half-finished block on a firewall you manage over the network can lock you out of your own unit.

show displays what you changed compared with the defaults. show full-configuration displays everything. get reports status. diagnose is the troubleshooting namespace, and many of its commands generate a lot of output or load, so you learn them deliberately. execute performs an action, such as ping, traceroute, a backup or a reboot.

Two small helpers matter more than their size: a question mark shows what can come next, and Tab completes a name. Use them. Typing options from memory is how typing errors become outages.

### Know your memory

get system status tells you the version, serial number and hostname. diagnose hardware sysinfo conserve tells you the total memory, how much is used, and where the thresholds are. A FortiGate has a protective behaviour called conserve mode: when memory use passes the red threshold (88% of total RAM by default) the unit changes how services such as antivirus work, to avoid running out of memory altogether. At the extreme threshold (95% by default) new sessions are dropped. You will return to conserve mode in the monitoring lesson. For now, the baseline reading matters: you want to know what a healthy unit in your office looks like, so that you can recognise an unhealthy one.

### What 2 GB takes away

The guide's list for FortiGate 40F and 60F units is long, but it is easier to remember as three groups.

First, features that rely on a proxy: from FortiOS 7.6.0 most proxy-based inspection is gone on these units. That means policies that buffer and inspect whole files in a proxy, the explicit and transparent web proxies, WAN optimization, and the profiles that exist only in proxy mode: Video Filter, Inline CASB, ICAP, Web Application Firewall and SSH Filter. ZTNA is gone with the proxy. The one exception brought back in 7.6.5 is proxy-based inspection for the email protocols: SMTP, POP3, IMAP and NNTP, and their secure variants.

Second, GUI features: the Physical Topology, Logical Topology and Security Rating pages are removed, as is the gui-rest-api-cache setting. The unit still shows PSIRT advisory warnings.

Third, upgrade behaviour. If a unit is upgraded from an older release that used proxy features, the policy is converted to flow mode and proxy-only settings are removed. The guide's advice is to take a backup before upgrading and to review all policies afterwards, to make sure that any removed setting does not leave a hole. This is why this course teaches flow-based inspection throughout: it is the mode the 60F is built to run.

### Common first-day errors

A few mistakes appear again and again. Connecting the management computer to the wrong port is the most common; the unit looks dead, but you are simply on the WAN side. Changing the internal subnet but leaving the old DHCP scope, so clients get addresses that do not match their gateway, is next. A third is believing that the lab VM and the appliance are twins. The VM is excellent for learning syntax and testing policy logic, but it has no hardware switch and no 2 GB limit. A professional keeps a short note beside each lab result: "verified on VM; confirm on 60F".

### A worked scenario: the Saturday replacement

Imagine a practice whose old firewall fails on a Friday evening, and a replacement 60F is delivered Saturday morning. The tempting plan is to cable it into the rack and see what happens. The professional plan takes about the same time and avoids most of the grief.

First, stage the unit on a bench or desk, away from the patient network. Connect a laptop to the management port, give the laptop a 192.168.1.x address, and log in at https://192.168.1.99. Change the password, which the unit forces anyway, and store it. Run get system status and confirm the firmware build; if the build is old, read the release notes before deciding to upgrade, because the guide warns that installing new firmware without reviewing the notes can change settings in unexpected ways. Run diagnose hardware sysinfo conserve to confirm the unit is the 2 GB class and to record the memory thresholds. Check that the unit is registered and that the contract is attached to the practice's own account.

Second, restore or rebuild the configuration. If you have a backup of the old unit's configuration from the same model family and firmware generation you may restore it, but the guide's upgrade notes for 2 GB units show why you must then review every policy: settings that used proxy features may be converted or removed. If you have no backup, you build from the runbook, which is exactly why this course makes you write one.

Third, test before cutting over. Bring up the WAN, confirm it receives an address, confirm a test laptop on the internal network gets a lease from the default DHCP server and can browse. Only then move the cables. Keep the old unit powered and labelled for a day, if it is still alive, as a fallback.

The point of the scenario is that each step in this lesson, the password change, the baseline, the memory check, the registration, is a protection against a specific failure: an open default account, an unknown firmware state, a feature that does not exist on this hardware, or a unit nobody can support. Professional work is mostly the habit of asking, before every action, "what is the failure I am protecting against?"

### Check your understanding

1. What address, account and subnet do you need to reach a factory-default 60F, and what happens at the first login in FortiOS 7.6.9?
2. Your colleague proposes the explicit web proxy to log every site visited from the front desk. Using the guide's 2 GB list, say whether it will work on a 60F and what you would propose instead.
3. You type config system interface, edit port1 and set one field, then your SSH session drops before you type next and end. What do you check when you reconnect, and why?

## Key terms
- Default administrator (admin, blank password until the first login)
- Management interface and the 192.168.1.99 default address
- Password policy (enforced from FortiOS 7.6.5)
- FortiCare registration and the seven-day setup period
- CLI verbs: config, edit, set, next, end, abort, show, get, diagnose, execute
- Conserve mode and memory thresholds
- 2 GB RAM hardware class
- Flow-based inspection
- Maturity tag (Feature or Mature)

## References
- FortiOS 7.6.9 Administration Guide: Getting started, "Setting up FortiGate for management access" and "Logging in to FortiOS GUI"
- FortiOS 7.6.9 Administration Guide: "Proxy-related features not supported on FortiGate 2 GB RAM models" and "GUI features not supported on FortiGate 2 GB RAM models"
- FortiOS 7.6.9 Administration Guide: "Default DHCP server for entry-level FortiGates"
- FortiOS 7.6.9 Administration Guide: System, "Conserve mode" and "Password policy"
- FortiOS 7.6.9 CLI Reference: config system global (memory thresholds)

## Prompts
1. A new 60F arrives at the practice a day before an installer visit. Argue for the order in which you would do these four things: change the password, register the unit and contract, back up the configuration, and connect it to the patient network. Say what could go wrong if any one is done out of order.
2. The guide removes most proxy-based inspection from 2 GB RAM units. Make the case for or against buying a larger model for the practice, using one concrete feature you would lose on a 60F and one cost of the alternative. State what evidence from the unit itself would change your mind.

## Discussion rubric
Use of the guide | The post cites specific behaviour from the 7.6.9 guide (default address, password policy, the 2 GB list) rather than general claims
Reasoning about the practice | The post ties each point to a real dependency in a dental office (the practice-management server, imaging, phones, the second office)
Weighing trade-offs | The post names what could go wrong and what evidence would change the position

## Homework
title: Lab 1: Baseline the 60F and make one safe change
points: 100
Work on your FortiOS 7.6.9 lab VM (and, if you have read-only access, compare against a production 60F; do not change production).

1. Log in as admin. If the VM prompts you to set a password, choose one that meets the policy (12 or more characters, upper, lower, number, special character) and record where you stored it.
2. From the CLI run get system status, diagnose hardware sysinfo conserve and get system performance status. Save each output with the date to your runbook file.
3. In the GUI open Dashboard > Status and note the firmware version and whether it carries the Mature or Feature tag.
4. Set the hostname:

```
config system global
    set hostname <your-lab-name>
end
```

Run show system global and confirm the hostname appears. Then start a second change, type set timezone ? to see the list, and leave the block with abort. Run show system global again and confirm that nothing from the aborted block was saved.
5. Open System > Settings and note where the administration settings and the password policy are. Do not change them yet.
6. Make a table of the features the guide says are unavailable on 2 GB RAM units. Add a column saying whether the practice planned to use each one.
7. Write the first page of your runbook: unit identity, firmware, baseline memory figures, access method, and your ordered first-day checklist with a one-line reason for each step.

Hand in the runbook page, the command outputs and the 2 GB table.

## Homework rubric
Evidence | Every output is saved with date and command, and the aborted-block test is shown | Outputs saved with commands | Outputs without dates or commands | Outputs missing
2 GB RAM table | At least five features with practice relevance and the guide section named | At least four features listed | Fewer than three features | No table
Checklist and reasoning | Ordered checklist with a reason for each step that refers to a failure it prevents | Ordered checklist with brief reasons | Checklist without reasons | No checklist

## Quiz
### Q choice 1
A factory-default FortiGate is connected to a management computer set to 192.168.1.50/24. Which address do you browse to for the GUI?
a) https://192.168.1.1
b) https://192.168.1.99
c) https://10.0.0.1
d) http://192.168.0.254
answer: b
why: The Administration Guide says the management or internal interface answers HTTPS at 192.168.1.99 by default.

### Q truefalse 1
On a factory-default FortiGate the admin account has no password, and in FortiOS 7.6.9 the first login forces you to set one that meets the password policy.
answer: true
why: The default admin has a blank password; since 7.6.5 the password policy is enforced, so the Change Password dialog appears.

### Q choice 1
Which password meets the FortiOS 7.6.9 default policy?
a) dentaloffice
b) Dental2024
c) Dental-Office-2026!
d) D3nt@l!
answer: c
why: The policy needs at least 12 characters with one uppercase letter, one lowercase letter, one number and one special character. Only option c satisfies all of them.

### Q choice 2
You want the full FortiOS version, serial number and hostname of a unit you have just reached over SSH. Which command do you run?
a) show system interface
b) get system status
c) execute ping 8.8.8.8
d) diagnose sniffer packet any
answer: b
why: get system status reports version, build, serial number and hostname. The others show interfaces, test connectivity and capture packets.

### Q choice 2
Which command tells you whether a FortiGate has about 2 GB of RAM and where its conserve-mode thresholds are?
a) get router info routing-table all
b) diagnose hardware sysinfo conserve
c) execute backup config
d) show firewall policy
answer: b
why: The guide uses diagnose hardware sysinfo conserve to show total RAM, usage and the thresholds, and to confirm 2 GB models.

### Q choice 2
Which of these can you not run on a FortiGate 60F running FortiOS 7.6.9, according to the Administration Guide?
a) Flow-based antivirus
b) Proxy-based inspection of SMTP traffic
c) The explicit web proxy
d) A DHCP server on the internal interface
answer: c
why: Explicit and transparent proxies are listed as unsupported on 2 GB RAM models. Proxy inspection for email protocols was restored in 7.6.5.

### Q choice 3
You start editing config system interface for port1, type two set commands, and then your session drops before you type next or end. What is the safest assumption?
a) The changes are saved because set writes immediately
b) The changes may be unsaved and must be checked with show after you reconnect
c) The unit has rebooted to its factory state
d) The changes are saved to flash only after midnight
answer: b
why: The config block is committed by next and end. After a drop you reconnect and check with show rather than assuming.

### Q truefalse 3
In the FortiOS CLI, typing abort inside a config block leaves the block without saving the changes you entered in it.
answer: true
why: abort discards the pending block, while end saves it.

### Q choice 4
Why is a unit not registered under an account the practice controls a risk?
a) It cannot route traffic
b) The practice may be unable to renew contracts, obtain firmware or recover the unit later
c) It cannot use a VLAN
d) The CLI is disabled
answer: b
why: Registration and the service contract give access to support, firmware and FortiGuard services. If they are held in an individual's personal account they are hard to recover.

### Q short 4
In two or three sentences, explain what must be finished before a new 60F carries patient traffic, and why password and backup come before the connection to the clinical network.
answer: The admin password must be changed to meet the policy because the default account is known to everyone; the unit should be registered and on tested firmware; a baseline and an encrypted backup must exist so that a bad change or a reset can be undone; only then is it connected to the patient network, so that no patient traffic depends on an unsecured or unrecoverable device.
why: A good answer names the default-credential risk, the recovery value of a backup, and the principle of securing before connecting.
