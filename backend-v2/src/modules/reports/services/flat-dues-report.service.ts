import { Types } from 'mongoose';
import { BillModel } from '../../billing/models/bill.model';
import { FlatModel } from '../../society/models/flat.model';
import { UserModel } from '../../users/models/user.model';
import { normalizeReportDateRange, resolveWingCode, societyMatch } from '../utils/filters';

export type FlatDuesQuery = {
  from?: Date;
  to?: Date;
  wingCode?: string;
  wingId?: string;
  flatId?: string;
  /** When true, only flats with a balance due are returned. */
  onlyDue?: boolean;
};

export type FlatDuesRow = {
  flatId: string;
  wingCode: string;
  flatNumber: string;
  flatLabel: string;
  ownerName: string;
  maintenanceDuePaise: number;
  amountReceivedPaise: number;
  interestPaise: number;
  balanceDuePaise: number;
  billCount: number;
};

export type FlatDuesTotals = {
  flatCount: number;
  maintenanceDuePaise: number;
  amountReceivedPaise: number;
  interestPaise: number;
  balanceDuePaise: number;
};

export const UNASSIGNED_OWNER = 'Unassigned';

/** `A` + `A-102` / `102` / `A102` → `A-102` (mirrors the app's formatFlatLabel). */
export function formatFlatLabel(wingCode: string, flatNumber: string): string {
  const wing = (wingCode ?? '').trim().toUpperCase();
  let number = (flatNumber ?? '').trim().toUpperCase();
  if (!wing) return number;
  const prefix = `${wing}-`;
  while (number.startsWith(prefix)) number = number.slice(prefix.length);
  if (number.startsWith(wing) && /^\d/.test(number.slice(wing.length))) {
    number = number.slice(wing.length).replace(/^-+/, '');
  }
  if (!number || number === wing) return wing;
  return `${wing}-${number}`;
}

type BillAgg = {
  _id: Types.ObjectId;
  wingCode: string;
  flatNumber: string;
  ownerNameSnapshot: string;
  maintenanceDuePaise: number;
  principalPaidPaise: number;
  outstandingPrincipalPaise: number;
  interestPaidPaise: number;
  unpaidInterestPaise: number;
  billCount: number;
};

/**
 * Flat-wise dues register (one row per flat), matching the society's Excel format:
 * Wing · Flat · Owner · Maintenance due · Amount received · Interest · Balance due.
 *
 * Per flat, over non-cancelled bills whose billing period starts in [from, to]:
 * - maintenanceDue = Σ bill total (maintenance + services + adjustments)
 * - interest       = Σ interest paid + Σ unpaid interest (see `unpaidInterestPaise`)
 * - received       = Σ principal paid + Σ interest paid
 * - balanceDue     = maintenanceDue + interest − received
 *                  = Σ outstanding principal + Σ unpaid interest
 */
export async function getFlatDuesReport(societyId: string, query: FlatDuesQuery = {}) {
  const { from, to } = normalizeReportDateRange(query);
  const wingCode = await resolveWingCode(societyId, query);
  const match: Record<string, unknown> = {
    ...societyMatch(societyId),
    billingPeriodStart: { $gte: from, $lte: to },
    status: { $ne: 'CANCELLED' },
  };
  if (wingCode) match.wingCodeSnapshot = wingCode;
  if (query.flatId) match.flatId = new Types.ObjectId(query.flatId);

  const accrued = { $max: [0, { $ifNull: ['$interestAccruedPaise', 0] }] };
  const paidInterest = { $max: [0, { $ifNull: ['$interestPaidPaise', 0] }] };
  // Same rule as billing/utils/bill-totals.ts#unpaidInterestPaise: legacy PAID bills
  // with no stored interest payment are fully settled.
  const unpaidInterest = {
    $cond: [
      {
        $and: [
          { $eq: ['$status', 'PAID'] },
          { $lte: ['$outstandingPrincipalPaise', 0] },
          { $eq: [paidInterest, 0] },
        ],
      },
      0,
      { $max: [0, { $subtract: [accrued, paidInterest] }] },
    ],
  };

  const aggs = await BillModel.aggregate<BillAgg>([
    { $match: match },
    { $sort: { billingPeriodStart: 1 } },
    {
      $group: {
        _id: '$flatId',
        wingCode: { $last: '$wingCodeSnapshot' },
        flatNumber: { $last: '$flatNumberSnapshot' },
        ownerNameSnapshot: { $last: '$ownerNameSnapshot' },
        maintenanceDuePaise: { $sum: '$totalAmountPaise' },
        principalPaidPaise: { $sum: '$amountPaidPaise' },
        outstandingPrincipalPaise: { $sum: '$outstandingPrincipalPaise' },
        interestPaidPaise: { $sum: paidInterest },
        unpaidInterestPaise: { $sum: unpaidInterest },
        billCount: { $sum: 1 },
      },
    },
  ]);

  // Current owner (live) wins over the bill snapshot; vacant/unsold flats show "Unassigned".
  const flats = await FlatModel.find({ _id: { $in: aggs.map((a) => a._id) } })
    .select('_id floor position activeOwnerUserId')
    .lean();
  const flatById = new Map(flats.map((f) => [String(f._id), f]));
  const ownerIds = flats
    .map((f) => f.activeOwnerUserId)
    .filter((id): id is Types.ObjectId => Boolean(id));
  const owners = ownerIds.length
    ? await UserModel.find({ _id: { $in: ownerIds } }).select('_id name').lean()
    : [];
  const ownerNameById = new Map(owners.map((u) => [String(u._id), String(u.name ?? '').trim()]));

  const rows: (FlatDuesRow & { floor: number; position: number })[] = aggs.map((a) => {
    const flat = flatById.get(String(a._id));
    let ownerName = UNASSIGNED_OWNER;
    if (flat?.activeOwnerUserId) {
      ownerName = ownerNameById.get(String(flat.activeOwnerUserId)) || UNASSIGNED_OWNER;
    } else if (!flat) {
      ownerName = (a.ownerNameSnapshot ?? '').trim() || UNASSIGNED_OWNER;
    }
    const interestPaise = a.interestPaidPaise + a.unpaidInterestPaise;
    const amountReceivedPaise = a.principalPaidPaise + a.interestPaidPaise;
    return {
      flatId: String(a._id),
      wingCode: a.wingCode,
      flatNumber: a.flatNumber,
      flatLabel: formatFlatLabel(a.wingCode, a.flatNumber),
      ownerName,
      maintenanceDuePaise: a.maintenanceDuePaise,
      amountReceivedPaise,
      interestPaise,
      balanceDuePaise: Math.max(0, a.outstandingPrincipalPaise) + a.unpaidInterestPaise,
      billCount: a.billCount,
      floor: flat?.floor ?? 0,
      position: flat?.position ?? 0,
    };
  });

  rows.sort(
    (x, y) =>
      x.wingCode.localeCompare(y.wingCode) ||
      x.floor - y.floor ||
      x.position - y.position ||
      x.flatLabel.localeCompare(y.flatLabel, undefined, { numeric: true }),
  );

  const items: FlatDuesRow[] = rows
    .filter((r) => !query.onlyDue || r.balanceDuePaise > 0)
    .map(({ floor: _f, position: _p, ...r }) => r);

  const totals: FlatDuesTotals = items.reduce(
    (t, r) => ({
      flatCount: t.flatCount + 1,
      maintenanceDuePaise: t.maintenanceDuePaise + r.maintenanceDuePaise,
      amountReceivedPaise: t.amountReceivedPaise + r.amountReceivedPaise,
      interestPaise: t.interestPaise + r.interestPaise,
      balanceDuePaise: t.balanceDuePaise + r.balanceDuePaise,
    }),
    {
      flatCount: 0,
      maintenanceDuePaise: 0,
      amountReceivedPaise: 0,
      interestPaise: 0,
      balanceDuePaise: 0,
    },
  );

  return {
    from: from.toISOString(),
    to: to.toISOString(),
    wingCode: wingCode ?? null,
    onlyDue: Boolean(query.onlyDue),
    items,
    totals,
  };
}
