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
      lat, lon = params[:lat].to_f, params[:lon].to_f
      @city = fetch_city_name(lat, lon, api_key) || "Your Location"
    else
      @city = params[:city].presence || "Las Vegas"
      return @error = "City missing" if @city.blank?
      lat, lon = fetch_city_coordinates(@city, api_key)
      return if lat.nil? || lon.nil?
    end

    # ---------- Weather ----------
    weather_data = fetch_weather(lat, lon, api_key)
    return @error = "Unable to fetch weather data" unless weather_data.present?

    @last_updated_at = Time.at(weather_data["dt"]).localtime if weather_data["dt"]
    @temperature = weather_data.dig("main", "temp")
    @feels_like = weather_data.dig("main", "feels_like")
    @humidity = weather_data.dig("main", "humidity")
    @wind_speed = weather_data.dig("wind", "speed")
    @condition = weather_data.dig("weather", 0, "description")&.capitalize

    @precipitation = weather_data.dig("rain", "1h") || weather_data.dig("snow", "1h")
    @precipitation_type =
      weather_data.key?("rain") ? "Rain" :
      weather_data.key?("snow") ? "Snow" : nil

    # ---------- Air Quality (IQAir – already AQI) ----------
    @aqi = fetch_aqi(lat, lon)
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
  end

  def fetch_city_coordinates(city, api_key)
    url = URI("https://api.openweathermap.org/geo/1.0/direct?q=#{URI.encode_www_form_component(city)}&limit=1&appid=#{api_key}")
    data = JSON.parse(Net::HTTP.get(url)) rescue []
    return @error = "City not found" if data.empty?
    [ data[0]["lat"], data[0]["lon"] ]
  end

  # ---------- Weather ----------
  def fetch_weather(lat, lon, api_key)
    url = URI("https://api.openweathermap.org/data/2.5/weather?lat=#{lat}&lon=#{lon}&units=metric&appid=#{api_key}")
    JSON.parse(Net::HTTP.get(url))
  rescue
    nil
  end

  # ---------- Air Quality (IQAir) ----------
  def fetch_aqi(lat, lon)
    api_key = ENV["IQAIR_API_KEY"]
    return "N/A" unless api_key.present?

    lat = lat.to_f
    lon = lon.to_f

    url = URI("https://api.airvisual.com/v2/nearest_city?lat=#{lat}&lon=#{lon}&key=#{api_key}")
    data = JSON.parse(Net::HTTP.get(url))

    data.dig("data", "current", "pollution", "aqius")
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

  # ---------- Forecast ----------
  def fetch_forecast(lat, lon, api_key)
    url = URI("https://api.openweathermap.org/data/2.5/forecast?lat=#{lat}&lon=#{lon}&units=metric&appid=#{api_key}")
    data = JSON.parse(Net::HTTP.get(url)) rescue nil
    return [] unless data

    data["list"]
      .group_by { |f| Date.parse(f["dt_txt"]) }
      .map do |date, entries|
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
    conditions << "very hot" if @feels_like&.>= 35
    conditions << "warm" if @feels_like&.between?(30, 34)
    conditions << "very cold" if @feels_like&.<= 5
    conditions << "very humid" if @humidity&.>= 80
    conditions << "dry" if @humidity&.<= 30
    conditions << "windy" if @wind_speed&.>= 10
    conditions << "breezy" if @wind_speed&.between?(6, 9)

    air_quality =
      case @aqi
      when 0..50 then "good air quality"
      when 51..100 then "moderate air quality"
      when 101..150 then "unhealthy air quality"
      when 151..200 then "very unhealthy air quality"
      else "hazardous air quality"
      end

    summary = conditions.any? ?
      "#{conditions.join(' and ').capitalize} with #{air_quality}." :
      "Mild conditions with #{air_quality}."

    "#{summary} #{build_weather_advice}"
  end

  def build_weather_advice
    return "Avoid prolonged outdoor exposure." if @aqi.is_a?(Integer) && @aqi >= 300
    return "Reduce strenuous outdoor activity if possible." if @aqi.is_a?(Integer) && @aqi >= 200
    return "Consider taking it easy outdoors." if @aqi.is_a?(Integer) && @aqi >= 150
    return "Sensitive individuals may want to take precautions." if @aqi.is_a?(Integer) && @aqi >= 100
    return "Stay hydrated and avoid outdoor activity during peak hours." if @feels_like&.>= 38
    return "Wear light clothing and take breaks if outdoors." if @feels_like&.>= 32
    return "Dress warmly." if @feels_like&.<= 12
    return "Be cautious outdoors and secure loose items." if @wind_speed&.>= 12
    "Enjoy your day."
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
