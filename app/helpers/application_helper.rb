# app/helpers/application_helper.rb
module ApplicationHelper
  require "net/http"
  require "json"
  require "uri"

  # Get a background image URL for a given city
  def city_background_image(city)
    city = city.to_s.strip.titleize
    return default_background_image if city.blank?

    # Use Rails cache to store Unsplash URL per city (expires in 2 hours)
    Rails.cache.fetch("background_image/#{city}", expires_in: 2.hours) do
      fetch_unsplash_image_url(city) || default_background_image
    end
  end

  # Store recent city names in session (max 5)
  def store_recent_city(city)
    return if city.blank?

    session[:recent_cities] ||= []
    city = city.strip.titleize

    # Remove duplicates, add to front
    session[:recent_cities].delete(city)
    session[:recent_cities].unshift(city)

    # Keep only the 5 most recent cities
    session[:recent_cities] = session[:recent_cities].take(5)
  end

  # Safe fallback image URL
  def default_background_image
    "/default_bg.jpg" # Place a default image in app/assets/images
  end

  private

  # Fetch Unsplash image URL for the city
  def fetch_unsplash_image_url(city)
    api_key = ENV["UNSPLASH_ACCESS_KEY"]
    return nil if api_key.blank?

    query = URI.encode_www_form_component(city)
    url = URI("https://api.unsplash.com/search/photos?query=#{query}&per_page=1&orientation=landscape&client_id=#{api_key}")

    response = Net::HTTP.get_response(url)
    return nil unless response.is_a?(Net::HTTPSuccess)

    data = JSON.parse(response.body)
    data.dig("results", 0, "urls", "regular")
  rescue StandardError => e
    Rails.logger.warn "Unsplash API failed: #{e.message}"
    nil
  end
end
