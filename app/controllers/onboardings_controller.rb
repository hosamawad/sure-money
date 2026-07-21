class OnboardingsController < ApplicationController
  layout "wizard"

  before_action :set_user
  before_action :load_invitation

  def show
  end

  def preferences
  end

  def subscriptions
    recurring_transactions = Current.family.recurring_transactions
                                     .accessible_by(Current.user)
                                     .active
                                     .where(destination_account_id: nil)
                                     .where("amount > 0")
                                     .includes(:merchant, :account)
                                     .order(next_expected_date: :asc)

    @detected_subscriptions = recurring_transactions.first(10)

    cost_series = recurring_transactions.with_family_currency(Current.family)
    @total_annualized_cost = RecurringTransaction.total_annualized_cost(cost_series)
  end

  def budget
    @budget = Budget.find_or_bootstrap(Current.family, start_date: Date.current, user: @user)
  end

  def trial
  end

  private
    def set_user
      @user = Current.user
    end

    def load_invitation
      @invitation = Current.family.invitations.accepted.find_by(email: Current.user.email)
    end
end
