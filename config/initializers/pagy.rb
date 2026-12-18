require "pagy/extras/overflow"

Pagy::DEFAULT[:limit] = 24
# A page past the end shows the last page instead of raising.
Pagy::DEFAULT[:overflow] = :last_page
