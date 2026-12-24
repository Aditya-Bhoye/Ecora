# Email banner prompts (ChatGPT image generation)

One banner per email type. Generate each image, save it in this folder with the file name shown
(`.png` or `.jpg`), then run `npm run deploy`: it resizes every banner to 1200 px wide, uploads it,
and the emails pick it up automatically. An email type without a banner is sent without one.

## Style (paste this before every prompt)

> Wide horizontal email banner, 3:1 aspect ratio (1536×512). Soft, premium product photography in
> natural daylight, shallow depth of field, calm and uncluttered composition with the subject on the
> right third and quiet negative space on the left. Earthy palette: deep forest green (#13201A),
> leaf green (#008A45), fresh lime accents (#B5D334) and warm off-white linen (#F6F4EC). Only natural
> materials: bamboo, clay/terracotta, coconut shell, cotton, jute, wood, neem, beeswax, leaves.
> Absolutely no plastic, metal or synthetic fabric anywhere. No text, no letters, no numbers, no
> logos, no people's faces. Indian home feel, minimal, elegant, photorealistic.

## Prompts

| File name | Email | Prompt (after the style block) |
|---|---|---|
| `order_confirmed.png` | Order confirmed | A neat stack of natural kraft-paper parcels tied with jute twine, a sprig of fresh neem leaves tucked under the twine, resting on a light wooden table beside a small terracotta pot. Feeling: "your order is on its way to being packed". |
| `order_shipped.png` | Order shipped | A single kraft-paper parcel tied with jute twine sitting in a woven bamboo basket on the carrier rack of a wooden-framed bicycle, soft morning street light, blurred green leaves in the background. Feeling: on the move. |
| `order_delivered.png` | Delivered | An opened kraft-paper parcel on a doorstep woven jute mat, revealing bamboo toothbrushes, a coconut-shell bowl and a cotton tote folded inside, a potted tulsi plant beside the door. Feeling: arrival, delight. |
| `order_cancelled.png` | Order cancelled | A calm still life: an empty woven bamboo basket and a folded organic cotton cloth on a wooden shelf, one green leaf resting on the cloth, soft shadows. Feeling: gentle, reassuring, nothing lost. |
| `cart_reminder.png` | Items left in the bag | A cotton tote bag slightly open on a wooden bench, a bamboo kitchen set and a coconut-shell bowl peeking out, a single fallen leaf beside it. Feeling: "you left something behind". |
| `price_drop.png` | Wishlist price drop | Bamboo and clay kitchenware arranged on a linen cloth with a small handmade jute price tag tied to a bamboo spatula, the tag blank, sunlight falling on it. Feeling: a good deal on something you love. |
| `back_in_stock.png` | Back in stock | A wooden shelf being restocked: neatly lined-up coconut-shell bowls and bamboo cups, one spot just filled, fresh leaves on the shelf edge. Feeling: it's back. |
| `restock.png` | Time to restock | Everyday bathroom essentials on a wooden tray: bamboo toothbrushes, a bar of handmade soap on a coconut-shell dish, a jute scrubber, neem twigs, gentle steam light. Feeling: time for a fresh one. |
| `welcome_offer.png` | Welcome offer | A welcoming flat-lay on warm linen: a small gift wrapped in kraft paper and jute twine with a dried leaf, surrounded by a bamboo toothbrush, a clay cup, a cotton pouch and fresh green leaves. Feeling: a warm welcome gift. |
| `wishlist_nudge.png` | Wishlist is waiting | A few favourite eco products (clay tumbler, bamboo cutlery roll in a cotton pouch, coconut bowl) arranged on a wooden table, each with a tiny handmade paper heart tied with jute thread. Feeling: the things you saved. |
| `offer_campaign.png` | Special offer / festival | Festive Indian flat-lay on deep forest green cloth: clay diyas glowing softly, marigold petals, kraft-paper gift boxes tied with jute, bamboo and coconut-shell gifts, warm golden light. Feeling: celebration and gifting. |

Tips: if a result shows plastic, metal or text, ask ChatGPT to regenerate "with the same scene but
remove any plastic, metal and text". Keep the subject on the right so the banner still reads well
when Gmail crops it on phones.
