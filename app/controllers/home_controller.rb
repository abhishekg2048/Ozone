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
      if @aqi.is_a?(Integer)
        case @aqi
        when 0..50 then "aqi-good"
        when 51..100 then "aqi-moderate"
        when 101..150 then "aqi-unhealthy"
        when 151..200 then "aqi-very-unhealthy"
        else "aqi-hazardous"
        end
      else
        "aqi-unknown"
      end


    @weather_insight = build_weather_insight
    store_recent_city(@city)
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

  def build_weather_insight
  conditions = []

  # ---------- Temperature / Feels like ----------
  if @feels_like
    if @feels_like >= 35
      conditions << "extremely hot"
    elsif @feels_like >= 30
      conditions << "hot"
    elsif @feels_like <= 5
      conditions << "very cold"
    end
  end

  # ---------- Humidity ----------
  if @humidity
    if @humidity >= 80
      conditions << "very humid"
    elsif @humidity <= 30
      conditions << "dry"
    end
  end

  # ---------- Wind ----------
  if @wind_speed
    if @wind_speed >= 10
      conditions << "windy"
    elsif @wind_speed >= 6
      conditions << "breezy"
    end
  end

  # ---------- Air Quality ----------
  air_quality =
    case @aqi
    when 0..50 then "good air quality"
    when 51..100 then "moderate air quality"
    when 101..150 then "unhealthy air quality"
    when 151..200 then "very unhealthy air quality"
    else "hazardous air quality"
    end

  summary =
    if conditions.any?
      "#{conditions.join(' and ').capitalize} with #{air_quality}."
    else
      "Mild conditions with #{air_quality}."
    end

  advice = build_weather_advice

  "#{summary} #{advice}"
  end

  def build_weather_advice
  # Priority: air quality > extreme temps > comfort

  if @aqi.is_a?(Integer) && @aqi >= 300
  "Avoid prolonged outdoor exposure."
  elsif @aqi.is_a?(Integer) && @aqi >= 200
  "Reduce strenuous outdoor activity if possible."
  elsif @aqi.is_a?(Integer) && @aqi >= 150
  "Consider taking it easy outdoors."
  elsif @aqi.is_a?(Integer) && @aqi >= 100
  "Sensitive individuals may want to take precautions."

  # 🔥 Heat
  elsif @feels_like && @feels_like >= 38
  "Stay hydrated and avoid outdoor activity during peak hours."
  elsif @feels_like && @feels_like >= 32
  "Wear light clothing and take breaks if outdoors."

  # 🥶 COLD — moved UP and widened
  elsif @feels_like && @feels_like <= 10
  "Chilly conditions - dress warmly, especially if windy."

  # 💨 Wind
  elsif @wind_speed && @wind_speed >= 12
  "Be cautious outdoors and secure loose items."

  # 💧 Humidity
  elsif @humidity && @humidity >= 85
  "Expect discomfort and stay well hydrated."

  # 🌤 Ideal
  elsif @aqi.is_a?(Integer) && @aqi <= 50 && @feels_like && (18..26).include?(@feels_like)
  "Ideal weather for walking or running."
  else
  "Enjoy your day."
  end
  end

  def store_recent_city(city)
  session[:recent_cities] ||= []

  city = city.strip.titleize

  session[:recent_cities].delete(city)
  session[:recent_cities].unshift(city)
  session[:recent_cities] = session[:recent_cities].take(5)
  end
end
