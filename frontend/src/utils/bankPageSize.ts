export const bankPageSizes = [5, 10, 20, 50, 100]
const key = 'questrace:bank-page-size'

export function readBankPageSize() {
  const size = Number(localStorage.getItem(key))
  return bankPageSizes.includes(size) ? size : 10
}

export function saveBankPageSize(size: number) {
  localStorage.setItem(key, String(size))
}
