module DbHelpers
  # Runs the block in a savepoint so the surrounding test transaction survives the DB error.
  def expect_db_rejection(error_class, &block)
    expect { ActiveRecord::Base.transaction(requires_new: true, &block) }.to raise_error(error_class)
  end
end

RSpec.configure { |config| config.include DbHelpers }
