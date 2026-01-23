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
    redirect_to root_path(city: cities.sample)
  end

  def index
    api_key = ENV["OPENWEATHER_API_KEY"]
    return @error = "API key missing" unless api_key.present?

    # ---------- City Handling ----------
    if params[:lat].present? && params[:lon].present?
      lat, lon = params[:lat], params[:lon]
      @city = fetch_city_name(lat, lon, api_key) || "Your Location"
    else
      @city = params[:city].presence || "Las Vegas"
      return @error = "City missing" if @city.blank?
      lat, lon = fetch_city_coordinates(@city, api_key)
      return if lat.nil? || lon.nil?  # @error set inside fetch_city_coordinates
    end

    # ---------- Weather ----------
    weather_data = fetch_weather(lat, lon, api_key)
    if weather_data.present?
      @last_updated_at = Time.at(weather_data["dt"]).localtime if weather_data["dt"]
      @temperature = weather_data.dig("main", "temp")
      @feels_like = weather_data.dig("main", "feels_like")
      @humidity = weather_data.dig("main", "humidity")
      @wind_speed = weather_data.dig("wind", "speed")
      @condition = weather_data.dig("weather", 0, "description")&.capitalize

      @precipitation = weather_data.dig("rain", "1h") || weather_data.dig("snow", "1h")
      @precipitation_type = weather_data.key?("rain") ? "Rain" : weather_data.key?("snow") ? "Snow" : nil
    else
      @error = "Unable to fetch weather data"
      return
    end

    # ---------- Air Quality ----------
    @aqi = fetch_aqi(lat, lon, api_key)
    @aqi_class = aqi_class(@aqi)

    # ---------- Forecast ----------
    @forecast_data = fetch_forecast(lat, lon, api_key)
    @hourly_today = fetch_today_hourly(lat, lon, api_key)
    @show_precip = @hourly_today.any? { |h| h[:rain].present? || h[:snow].present? }

    # ---------- Insights ----------
    @weather_insight = build_weather_insight

    # ---------- Recent Cities ----------
    store_recent_city(@city)
  end

  private

  # ---------- City / Geocoding ----------
  def fetch_city_name(lat, lon, api_key)
    url = URI("https://api.openweathermap.org/geo/1.0/reverse?lat=#{lat}&lon=#{lon}&limit=1&appid=#{api_key}")
    data = JSON.parse(Net::HTTP.get(url)) rescue []
    data.any? ? data[0]["name"] : nil
  rescue
    nil
  end

  def fetch_city_coordinates(city, api_key)
    url = URI("https://api.openweathermap.org/geo/1.0/direct?q=#{URI.encode_www_form_component(city)}&limit=1&appid=#{api_key}")
    data = JSON.parse(Net::HTTP.get(url)) rescue []
    if data.empty?
      @error = "City not found"
      return [ nil, nil ]
    end
    [ data[0]["lat"], data[0]["lon"] ]
  rescue => e
    @error = "Unable to fetch city data: #{e.message}"
    [ nil, nil ]
  end

  # ---------- Weather & AQI ----------
  def fetch_weather(lat, lon, api_key)
    url = URI("https://api.openweathermap.org/data/2.5/weather?lat=#{lat}&lon=#{lon}&units=metric&appid=#{api_key}")
    JSON.parse(Net::HTTP.get(url))
  rescue
    nil
  end

  def fetch_aqi(lat, lon, api_key)
    url = URI("https://api.openweathermap.org/data/2.5/air_pollution?lat=#{lat}&lon=#{lon}&appid=#{api_key}")
    data = JSON.parse(Net::HTTP.get(url))
    pm25 = data.dig("list", 0, "components", "pm2_5")
    pm25 ? pm25_to_aqi(pm25) : "N/A"
  rescue
    "N/A"
  end

  def aqi_class(aqi)
    return "aqi-unknown" unless aqi.is_a?(Integer)

    case aqi
    when 0..50 then "aqi-good"
    when 51..100 then "aqi-moderate"
    when 101..150 then "aqi-unhealthy"
    when 151..200 then "aqi-very-unhealthy"
    else "aqi-hazardous"
    end
  end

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
    bp = breakpoints.find { |b| pm25.between?(b[0], b[1]) }
    return "N/A" unless bp
    c_low, c_high, i_low, i_high = bp
    (((i_high - i_low) / (c_high - c_low).to_f) * (pm25 - c_low) + i_low).round
  end

  # ---------- Forecast ----------
  def fetch_forecast(lat, lon, api_key)
    url = URI("https://api.openweathermap.org/data/2.5/forecast?lat=#{lat}&lon=#{lon}&units=metric&appid=#{api_key}")
    data = JSON.parse(Net::HTTP.get(url)) rescue nil
    return [] unless data

    # Group forecasts by day
    daily_groups = data["list"].group_by { |f| Date.parse(f["dt_txt"]) }

    # Simplified 5-day forecast
    daily_groups.map do |date, entries|
      temps = entries.map { |e| e["main"]["temp"] }
      feels = entries.map { |e| e["main"]["feels_like"] }
      {
        date: date,
        temp_min: temps.min.round,
        temp_max: temps.max.round,
        feels_min: feels.min.round,
        feels_max: feels.max.round,
        humidity_avg: (entries.map { |e| e["main"]["humidity"] }.sum / entries.size.to_f).round,
        condition: entries.group_by { |e| e["weather"][0]["description"] }
                          .max_by { |_k, v| v.size }&.first&.capitalize
      }
    end.first(5)
  end

  def fetch_today_hourly(lat, lon, api_key)
    url = URI("https://api.openweathermap.org/data/2.5/forecast?lat=#{lat}&lon=#{lon}&units=metric&appid=#{api_key}")
    data = JSON.parse(Net::HTTP.get(url)) rescue nil
    return [] unless data

    now = Time.current
    cutoff = now + 24.hours

    data["list"].map do |entry|
      time = Time.parse(entry["dt_txt"])
      next unless time.between?(now, cutoff)

      {
        time: time,
        temp: entry.dig("main", "temp")&.round,
        condition: entry.dig("weather", 0, "description")&.capitalize,
        wind: entry.dig("wind", "speed"),
        rain: entry.dig("rain", "3h"),
        snow: entry.dig("snow", "3h")
      }
    end.compact
  end

  # ---------- Weather Insight ----------
  def build_weather_insight
    conditions = []
    # Temperature
    if @feels_like
      conditions << "extremely hot" if @feels_like >= 35
      conditions << "hot" if @feels_like >= 30 && @feels_like < 35
      conditions << "very cold" if @feels_like <= 5
    end

    # Humidity
    if @humidity
      conditions << "very humid" if @humidity >= 80
      conditions << "dry" if @humidity <= 30
    end

    # Wind
    if @wind_speed
      conditions << "windy" if @wind_speed >= 10
      conditions << "breezy" if @wind_speed >= 6 && @wind_speed < 10
    end

    # Air Quality
    air_quality = case @aqi
    when 0..50 then "good air quality"
    when 51..100 then "moderate air quality"
    when 101..150 then "unhealthy air quality"
    when 151..200 then "very unhealthy air quality"
    else "hazardous air quality"
    end

    summary = conditions.any? ? "#{conditions.join(' and ').capitalize} with #{air_quality}." : "Mild conditions with #{air_quality}."
    "#{summary} #{build_weather_advice}"
  end

  def build_weather_advice
    # Priority: air quality > extreme temps > comfort
    if @aqi.is_a?(Integer)
      return "Avoid prolonged outdoor exposure." if @aqi >= 300
      return "Reduce strenuous outdoor activity if possible." if @aqi >= 200
      return "Consider taking it easy outdoors." if @aqi >= 150
      return "Sensitive individuals may want to take precautions." if @aqi >= 100
    end

    if @feels_like
      return "Stay hydrated and avoid outdoor activity during peak hours." if @feels_like >= 38
      return "Wear light clothing and take breaks if outdoors." if @feels_like >= 32
      return "Dress warmly." if @feels_like <= 12
    end

    if @wind_speed && @wind_speed >= 12
      "Be cautious outdoors and secure loose items."
    elsif @humidity && @humidity >= 85
      "Expect discomfort and stay well hydrated."
    elsif @aqi.is_a?(Integer) && @aqi <= 50 && @feels_like && (18..26).include?(@feels_like)
      "Ideal weather for walking or running."
    else
      "Enjoy your day."
    end
  end

  # ---------- Recent Cities ----------
  def store_recent_city(city)
    session[:recent_cities] ||= []
    city = city.strip.titleize
    session[:recent_cities].delete(city)
    session[:recent_cities].unshift(city)
    session[:recent_cities] = session[:recent_cities].take(5)
  end
end
