export interface Parcel {
  readonly weightGrams: number;
  readonly lengthCm: number;
  readonly widthCm: number;
  readonly heightCm: number;
  readonly fragile: boolean;
}

export interface ShippingQuote {
  readonly cost: number;
  readonly days: number;
  readonly carrier: string;
  readonly notes: readonly string[];
}

export function shippingQuote(parcel: Parcel, zone: string, speed: string): ShippingQuote {
  const notes: string[] = [];
  let billable = parcel.weightGrams;
  const volumetric = Math.ceil((parcel.lengthCm * parcel.widthCm * parcel.heightCm) / 5);
  if (volumetric > billable) {
    billable = volumetric;
    notes.push('volumetric weight');
  }
  if (billable <= 0) {
    return { cost: 0, days: 0, carrier: 'none', notes: ['empty parcel'] };
  }
  const kilos = Math.ceil(billable / 1000);
  if (kilos > 30) {
    return { cost: 0, days: 0, carrier: 'none', notes: [...notes, 'over 30 kg'] };
  }
  const longest = Math.max(parcel.lengthCm, parcel.widthCm, parcel.heightCm);
  if (zone === 'domestic' && speed === 'standard' && billable <= 250 && longest <= 30 && !parcel.fragile) {
    notes.push('letter rate');
    return { cost: 180, days: 2, carrier: 'post', notes };
  }
  if (zone === 'world' && speed === 'express') {
    let euros = 39.9 + kilos * 6;
    if (parcel.fragile) {
      euros += 4.5;
      notes.push('fragile');
    }
    if (longest > 100) {
      euros += 12;
      notes.push('oversize');
    }
    return { cost: Math.round(euros * 100) / 100, days: kilos > 20 ? 6 : 4, carrier: 'air partner', notes };
  }
  let cost = 0;
  let days = 0;
  let carrier = '';
  if (zone === 'domestic') {
    if (speed === 'express') {
      cost = 990 + kilos * 120;
      days = 1;
      carrier = 'courier';
    } else {
      cost = 490 + kilos * 80;
      days = 3;
      carrier = 'post';
    }
  } else if (zone === 'europe') {
    if (speed === 'express') {
      cost = 1890 + kilos * 250;
      days = 2;
      carrier = 'courier';
    } else {
      cost = 1190 + kilos * 150;
      days = 5;
      carrier = 'post';
    }
  } else if (zone === 'world') {
    cost = 2490 + kilos * 400;
    days = 12;
    carrier = 'sea';
  } else {
    return { cost: 0, days: 0, carrier: 'none', notes: [`unknown zone ${zone}`] };
  }
  if (parcel.fragile) {
    cost += 350;
    notes.push('fragile');
  }
  if (longest > 100) {
    cost += 900;
    days += 1;
    notes.push('oversize');
  }
  if (kilos > 20) {
    days += 2;
    notes.push('heavy');
  }
  if (speed !== 'express' && speed !== 'standard') {
    notes.push(`unknown speed ${speed}, sent standard`);
  }
  return { cost, days, carrier, notes };
}
