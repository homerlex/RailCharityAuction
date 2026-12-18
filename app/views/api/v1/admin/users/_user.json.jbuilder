# Explicit allowlist: never password_digest or sessions.
json.id user.id
json.name user.name
json.email_address user.email_address
json.role user.role
json.must_change_password user.must_change_password
json.created_at user.created_at.utc.iso8601
