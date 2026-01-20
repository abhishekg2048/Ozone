class HomeController < ApplicationController
  require "net/http"
  require "json"
  require "uri"

  def random
  cities = [
  "New York", "London", "Tokyo", "Paris", "Berlin", "Madrid", "Rome",
  "Sydney", "Melbourne", "Perth",
  "Dubai", "Muscat", "Doha",
  "Mumbai", "Delhi", "Bangkok",
  "Singapore", "Kuala Lumpur",
  "Cape Town", "Cairo", "Lagos",
  "São Paulo", "Buenos Aires",
  "Toronto", "Vancouver"
]

  random_city = cities.sample
  redirect_to root_path(city: random_city)
  end

  def index
    @city = params[:city].presence || "Las Vegas"
    api_key = ENV["OPENWEATHER_API_KEY"]

    # ---------- Geocoding ----------
    geo_url = URI(
      "https://api.openweathermap.org/geo/1.0/direct" \
      "?q=#{URI.encode_www_form_component(@city)}&limit=1&appid=#{api_key}"
    )

    geo_response = Net::HTTP.get(geo_url)
    geo_data = JSON.parse(geo_response)

    if geo_data.empty?
      @error = "City not found"
      return
    end

    lat = geo_data[0]["lat"]
    lon = geo_data[0]["lon"]

    # ---------- Weather ----------
    weather_url = URI(
      "https://api.openweathermap.org/data/2.5/weather" \
      "?lat=#{lat}&lon=#{lon}&units=metric&appid=#{api_key}"
    )

    weather_data = JSON.parse(Net::HTTP.get(weather_url))

    @temperature = weather_data.dig("main", "temp")
    @feels_like = weather_data.dig("main", "feels_like")
    @humidity = weather_data.dig("main", "humidity")
    @wind_speed = weather_data.dig("wind", "speed")

    # ---------- Air Pollution ----------
    pollution_url = URI(
      "https://api.openweathermap.org/data/2.5/air_pollution" \
      "?lat=#{lat}&lon=#{lon}&appid=#{api_key}"
    )

    pollution_data = JSON.parse(Net::HTTP.get(pollution_url))

    pm25 = pollution_data.dig("list", 0, "components", "pm2_5")

    if pm25
      @aqi = pm25_to_aqi(pm25)
    else
      @aqi = "N/A"
    end

    @aqi_class =
      case @aqi
      when 0..50 then "aqi-good"
      when 51..100 then "aqi-moderate"
      when 101..150 then "aqi-unhealthy"
      when 151..200 then "aqi-very-unhealthy"
      else "aqi-hazardous"
      end
  end

  private

  def pm25_to_aqi(pm25)
    breakpoints = [
      [ 0.0, 12.0, 0, 50 ],
      [ 12.1, 35.4, 51, 100 ],
      [ 35.5, 55.4, 101, 150 ],
      [ 55.5, 150.4, 151, 200 ],
      [ 150.5, 250.4, 201, 300 ],
      [ 250.5, 350.4, 301, 400 ],
      [ 350.5, 500.4, 401, 500 ]
    ]

    bp = breakpoints.find { |b| pm25 >= b[0] && pm25 <= b[1] }
    return "N/A" unless bp

    c_low, c_high, i_low, i_high = bp
    (((i_high - i_low) / (c_high - c_low).to_f) * (pm25 - c_low) + i_low).round
  end
end
