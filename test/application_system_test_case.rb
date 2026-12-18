require "test_helper"

# Capybara 3.40 resets Chrome sessions with CDP Storage.clearDataForOrigin(origin: "*"), which recent
# Chrome versions reject ("* is not a valid URL"). Clear cookies through CDP instead; each test
# navigates to about:blank between runs anyway. Remove once Capybara ships a fix.
module ChromeSessionResetWorkaround
  def execute_cdp(cmd, params = {})
    return super("Network.clearBrowserCookies") if cmd == "Storage.clearDataForOrigin" && params[:origin] == "*"

    super
  end
end
Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeSessionResetWorkaround)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 1000 ] do |options|
    options.add_argument("--no-sandbox")
    options.add_argument("--disable-dev-shm-usage")
    # Chrome's password manager / leak-detection prompt steals keyboard focus after sign-up.
    options.add_preference("credentials_enable_service", false)
    options.add_preference("profile.password_manager_enabled", false)
    options.add_preference("profile.password_manager_leak_detection", false)
    options.add_argument("--disable-features=PasswordLeakDetection,PasswordManagerOnboarding")
  end

  def sign_in(user, password: "password")
    visit new_session_path
    fill_in "Email", with: user.email_address
    fill_in "Password", with: password
    click_button "Sign in"
    assert_text user.name
  end

  def fill_in_address
    fill_in "Address line 1", with: "1 Main St"
    fill_in "City", with: "Springfield"
    fill_in "State", with: "IL"
    fill_in "ZIP code", with: "62701"
  end
end
