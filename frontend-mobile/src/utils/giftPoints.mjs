// #3582 D6: shared gift-point eligibility rules for H5 and weapp payment pages.
export const GIFT_POINTS_ALLOWED_TYPES = ['rent', 'renewal']

export function isGiftPointsAllowedType(type) {
  return GIFT_POINTS_ALLOWED_TYPES.includes(type)
}

export function shouldShowGiftEntry({ type, appliedCoupon, amountCents, maxGiftCents }) {
  const amount = Number(amountCents)
  const maxGift = Number(maxGiftCents)
  return !appliedCoupon &&
    isGiftPointsAllowedType(type) &&
    Number.isFinite(amount) && amount > 0 &&
    Number.isFinite(maxGift) && maxGift > 0
}
