/**
 * A wa.me link for a phone number, or null when it is too short to be one.
 * wa.me wants the country code without + or spaces; Pakistani numbers are
 * usually written 03xx…, so a leading 0 becomes 92.
 */
export function whatsappLink(phone: string, text = "") {
  let n = phone.replace(/[^\d+]/g, "");
  if (n.startsWith("+")) n = n.slice(1);
  else if (n.startsWith("00")) n = n.slice(2);
  else if (n.startsWith("0")) n = `92${n.slice(1)}`;
  return n.length >= 10 ? `https://wa.me/${n}${text ? `?text=${encodeURIComponent(text)}` : ""}` : null;
}
