# frozen_string_literal: true

require "test_helper"

# Chrome 158+ rejects CDP Storage.clearDataForOrigin with origin "*".
# Capybara 3.40 still passes "*", which blows up every system-test teardown.
module ChromeCdpClearDataFix
  def reset!
    return unless @browser
    return super if chromedriver_version < 73

    switch_to_window(window_handles.first)
    window_handles.slice(1..).each { |win| close_window(win) }

    timer = Capybara::Helpers.timer(expire_in: 10)
    begin
      clear_storage unless uniform_storage_clear?
      @browser.navigate.to("about:blank")
      wait_for_empty_page(timer)
    rescue *unhandled_alert_errors
      accept_unhandled_reset_alert
      retry
    end

    # Prefer cookies CDP; Chrome 158+ rejects origin "*". Storage was already
    # cleared above when clear_local_storage / clear_session_storage allow it.
    execute_cdp("Network.clearBrowserCookies")
  rescue Selenium::WebDriver::Error::WebDriverError
    # Browser already gone; nothing left to reset.
  end
end
Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeCdpClearDataFix)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 900 ]

  setup do
    # Layer toggles can load large GeoJSON; keep scripts from timing out mid-await.
    page.driver.browser.manage.timeouts.script = 120
  rescue Selenium::WebDriver::Error::WebDriverError, Capybara::NotSupportedByDriverError
    # Browser not ready yet on first setup before visit.
  end

  # Every page load polls /api/alerts; keep system tests off the live TDX feed.
  setup do
    @original_metro_alert_feed = Transit::MetroAlertFeed.method(:call)
    Transit::MetroAlertFeed.define_singleton_method(:call) { |**| [] }
  end

  teardown do
    Transit::MetroAlertFeed.define_singleton_method(:call, @original_metro_alert_feed) if @original_metro_alert_feed
  end

  # Sidebar landmark search must not call Google from CI/dev .env keys.
  setup do
    @original_google_maps_api_key = GoogleMaps.method(:api_key)
    GoogleMaps.define_singleton_method(:api_key) { nil }
  end

  teardown do
    GoogleMaps.define_singleton_method(:api_key, @original_google_maps_api_key) if @original_google_maps_api_key
  end

  setup do
    # Transport mode is URL-based (/ vs /bus). Clear any leftover preference from
    # older builds so rail tests are not stuck on the bus sidebar.
    page.execute_script(<<~JS)
      try {
        localStorage.removeItem('map-transport-mode')
        document.cookie = 'locale=; path=/; max-age=0'
      } catch (e) {}
    JS
  rescue Selenium::WebDriver::Error::WebDriverError, Capybara::NotSupportedByDriverError
    # Browser not ready yet on first setup before visit.
  end
end
