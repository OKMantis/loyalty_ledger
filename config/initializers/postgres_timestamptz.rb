# Store every datetime column as timestamptz (spec: expires_at timestamptz).
ActiveSupport.on_load(:active_record_postgresqladapter) do
  self.datetime_type = :timestamptz
end
