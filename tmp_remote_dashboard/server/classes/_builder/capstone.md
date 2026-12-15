# Capstone: The practice firewall runbook and tested configuration review

## Instructions
You are the new administrator for a three-chair dental practice with one FortiGate 60F running FortiOS 7.6 and a second small office connected by IPsec. The owner has asked for proof that the firewall can be managed, monitored and recovered by someone other than you. Using a lab VM or lab unit, produce a single document (the Runbook) with the following parts, each supported by pasted command output, log entries or screenshots from your own lab.

1. Inventory and design (lessons 1, 3, 4): unit model, firmware and maturity, the 2 GB RAM limits that apply to this practice, an address plan with VLANs, DHCP scopes, DNS and time sources, and a labelled description of which port connects to what.
2. Access and change control (lesson 2): administrator accounts and profiles, trusted hosts, management access, lockout and timeout settings, second factor choice, and your change process. Include a restore test of an encrypted backup.
3. Policy and WAN (lessons 5 and 6): the policy table with a comment on each policy, NAT and logging choices, the dual-WAN SD-WAN design with health check thresholds and a recorded failover test with times.
4. Protection (lessons 7 and 8): security profiles attached to the internet policy, SSL inspection decisions with exemptions and their reasons, proof of operation for each profile, and the measured cost on the unit.
5. Connectivity (lesson 9): the site-to-site tunnel with verification output and a remote-access design for staff that is correct for FortiOS 7.6 on a 2 GB unit.
6. Operations (lessons 10 and 11): the logging design with retention and destination, the monitoring routine, the baseline sheet, the maintenance calendar and the upgrade plan for the next firmware step.
7. Incident response (lesson 12): a plain-language runbook for five outages, a fault log from at least two planted faults with evidence, and a one-page after-action review.
8. Review: list the five greatest risks that remain in your design, with an owner and a date for each.

Submit one document. Every claim about FortiOS behaviour must be tied to the Administration Guide or CLI Reference, a command you ran, or a log you captured. State what you could not test on a lab VM and would test on the real 60F.

## Rubric
Design and inventory | Complete, accurate and specific to the practice; limits of the 2 GB class correctly applied | Mostly complete and accurate | Partly complete or generic | Missing or inaccurate
Access, change control and recovery | Least privilege, hardening and a verified restore are all shown with evidence | Most elements shown with evidence | Some elements, little evidence | Missing
Policy, WAN and protection | Policies are auditable; failover timed; profiles and SSL decisions justified and proven | Mostly sound with evidence | Partly sound or unproven | Unsound or missing
Connectivity, operations and maintenance | Tunnel verified, remote access correct for 7.6, monitoring and calendar realistic | Mostly correct and realistic | Partly correct | Incorrect or missing
Incident response and communication | Runbook usable by a non-specialist, fault log with evidence, honest risk list | Mostly usable and evidenced | Partly usable | Not usable or missing
