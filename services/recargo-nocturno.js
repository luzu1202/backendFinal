import {Prisma} from '../generated/prisma/client.ts';
export const NIGHT_SOURCE='https://www.trabajo.gob.ec/wp-content/uploads/2024/01/CODIGO_DEL_TRABAJO-CT.pdf#page=27';
export function nightPremium(hourlyBase,minutes){
 return new Prisma.Decimal(hourlyBase).times(minutes).div(60).times('0.25').toDecimalPlaces(2);
}
