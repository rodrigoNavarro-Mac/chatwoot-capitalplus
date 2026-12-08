class Captain::DevelopmentPolicy < ApplicationPolicy
  def index?
    true
  end

  def show?
    true
  end

  def available_bots?
    @account_user.administrator?
  end

  def create?
    @account_user.administrator?
  end

  def update?
    @account_user.administrator?
  end

  def destroy?
    @account_user.administrator?
  end

  def resync?
    @account_user.administrator?
  end

  def go_live?
    @account_user.administrator?
  end

  def rollback?
    @account_user.administrator?
  end
end
