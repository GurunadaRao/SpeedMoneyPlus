# Firestore cost model for SpeedMoney. All unit costs are ASSUMPTIONS (verify on GCP pricing page for asia-south1).
RD, WR, DL = 0.036/1e5, 0.108/1e5, 0.012/1e5   # USD per op (assumed Mumbai Standard edition)
FX = 88.0                                       # INR per USD (assumed)
FREE_R, FREE_W, FREE_D = 50_000*30, 20_000*30, 20_000*30  # monthly free quota (per project, per day*30)

# ---- per-loan unit costs (static-analysis estimates) ----
cycle = {  # reads, writes, deletes for ONE 12-EMI loan, from onboarding to closure
 'Onboarding + registration (once/customer)':        (40, 35, 0),
 'Browse, quote, apply':                             (67, 7, 0),
 'KYC, bank, agreement, admin review':               (478, 63, 0),
 'Document rendering (16 PDFs)':                     (16, 48, 0),
 'Disbursement (writes 12 instalment docs)':         (7, 21, 0),
 'Repayment x12 (customer views, order, settle, reminder, agent views)': (4656, 156, 0),
 'Customer inbox opens (3/mo x 51 reads x 12)':      (1836, 0, 0),
 'Overdue handling + late-fee job (20% of EMIs)':    (336, 24, 0),
 'Closure':                                          (2, 6, 0),
 'Notification docs + push receipts + push fan-out reads (68 notifications)': (382, 204, 136),
 'TTL deletes (receipts, orders, idempotency, webhooks)': (0, 0, 34),
}
R = sum(v[0] for v in cycle.values()); W = sum(v[1] for v in cycle.values()); D = sum(v[2] for v in cycle.values())
print(f"PER LOAN CYCLE  reads={R:,}  writes={W:,}  deletes={D:,}")
c = R*RD + W*WR + D*DL
print(f"  cost USD {c:.5f}  = INR {c*FX:.3f}   (reads {R*RD*FX:.3f} | writes {W*WR*FX:.3f} | deletes {D*DL*FX:.4f})")
for k,(r,w,d) in cycle.items():
    print(f"   {r:6,}R {w:4,}W {d:4,}D  {(r*RD+w*WR+d*DL)*FX:7.4f} INR  {k}")

# ---- fleet scenarios ----
front = (40+67+478+16+7+2+95, 35+7+63+48+21+6+36, 30)   # per NEW loan (front-end of cycle)
recur = ((R-front[0])/12, (W-front[1])/12, (D-front[2])/12)  # per ACTIVE loan-month
print("front-end per new loan", front, " recurring per active loan-month", tuple(round(x) for x in recur))

def scen(name, active, total, new_per_month, admins_online, admin_hours=8, workdays=22, analytics_loads_per_admin_day=10, instances=2):
    pay_day = active/30
    # 1) transactional
    tr = [new_per_month*front[i] + active*recur[i] for i in range(3)]
    # 2) admin console 30s poll: overview(10 counts)+kpis(13 queries)+notifications(50+count)+auth(3)
    agg = 16 + 8*total/1000
    poll = 3 + agg + 51 + 20 + min(pay_day,5000)
    polls = admins_online*admin_hours*120*workdays
    adm = polls*poll
    # 3) accounting snapshot daily: every ACTIVE+CLOSED loan + all its instalments, +1 write per loan
    acc_r = total*13*30; acc_w = total*30
    # 4) analytics overview full scans
    per_load = total + 60*pay_day + 6 + 2*active
    ana = admins_online*analytics_loads_per_admin_day*workdays*per_load
    # 5) doc worker: 2 empty queries / 5s, 24x7 (1 worker)
    wk = 2*(86400/5)*30
    # 6) other scheduled jobs (poll queries, dueSoon<=200/h, lateFees, reconcile<=800/d)
    jobs = 700*30 + min(active*0.1,200)*24*30 + active*0.05*14*30 + 800*30
    # 7) push listener extra instances: each extra instance re-reads each notification (1.25x)
    notif_month = active*(68/12) + new_per_month*20
    lst = (instances-1)*1.25*notif_month
    parts = {'transactional (per-loan)': tr[0], 'admin 30s polling': adm, 'accounting snapshot': acc_r, 'analytics page loads': ana,
             'doc worker polling': wk, 'scheduled jobs': jobs, 'extra listener instances': lst}
    reads = sum(parts.values()); writes = tr[1] + acc_w + notif_month*0; dels = tr[2]
    # writes: transactional + snapshot
    cost_r = max(0, reads-FREE_R)*RD; cost_w = max(0, writes-FREE_W)*WR; cost_d = max(0, dels-FREE_D)*DL
    tot = (cost_r+cost_w+cost_d)*FX
    print(f"\n=== {name}: active={active:,} total={total:,} new/mo={new_per_month:,} admins online={admins_online}")
    for k,v in parts.items(): print(f"   {v/1e6:9.2f}M reads/mo  {v*RD*FX:10,.0f} INR gross  {100*v/reads:5.1f}%  {k}")
    print(f"   TOTAL reads {reads/1e6:.2f}M  writes {writes/1e6:.2f}M  deletes {dels/1e6:.2f}M")
    print(f"   gross INR/mo {(reads*RD+writes*WR+dels*DL)*FX:,.0f}   after free tier INR/mo {tot:,.0f}  (USD {tot/FX:,.2f})  per active loan-month INR {tot/active:.2f}")
    return parts, reads, writes
scen('S1 pilot', 500, 1000, 100, 2)
scen('S2 growth', 5000, 10000, 1000, 5)
scen('S3 scale', 50000, 100000, 10000, 15)
# what-if fixes at S2/S3
print("\n-- single-admin poll cost (reads/poll) --")
for a,t in [(500,1000),(5000,10000),(50000,100000)]:
    print(a, 3+16+8*t/1000+51+20+a/30)
