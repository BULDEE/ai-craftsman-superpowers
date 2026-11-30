import type { Request, Response } from 'express';

export async function refundController(request: Request, response: Response): Promise<void> {
  const paidAt = new Date(String(request.body.paidAt));
  const amount = Number(request.body.amount);
  const days = (Date.now() - paidAt.getTime()) / 86_400_000;
  let refundable = 0;
  if (days <= 14) {
    refundable = amount;
  } else if (days <= 30) {
    refundable = amount * 0.5;
  } else if (request.body.vip === true) {
    refundable = amount * 0.25;
  }
  const fee = refundable > 1000 ? 25 : 0;
  response.json({ refundable: refundable - fee });
}
