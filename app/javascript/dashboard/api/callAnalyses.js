/* global axios */
import ApiClient from './ApiClient';

class CallAnalysesAPI extends ApiClient {
  constructor() {
    super('call_analyses', { accountScoped: true });
  }

  getNeedsReview() {
    return axios.get(this.url);
  }

  getRecent({
    since,
    until,
    agentId,
    inboxId,
    confidence,
    conversationType,
    page,
  } = {}) {
    return axios.get(`${this.url}/recent`, {
      params: {
        since,
        until,
        agent_id: agentId,
        inbox_id: inboxId,
        confidence,
        conversation_type: conversationType,
        page,
      },
    });
  }

  getDetail(id) {
    return axios.get(`${this.url}/${id}`);
  }

  retry(id) {
    return axios.post(`${this.url}/${id}/retry`);
  }

  saveReview(id, review) {
    return axios.put(`${this.url}/${id}/review`, { review });
  }

  getCalibration({ since, until, agentId } = {}) {
    return axios.get(`${this.url}/calibration`, {
      params: { since, until, agent_id: agentId },
    });
  }

  getContactability({ since, until, agentId, inboxId } = {}) {
    return axios.get(`${this.url}/contactability`, {
      params: { since, until, agent_id: agentId, inbox_id: inboxId },
    });
  }

  getPendingLeadCalls({ agentId } = {}) {
    return axios.get(`${this.url}/pending_lead_calls`, {
      params: { agent_id: agentId },
    });
  }

  getCalibrationQueue({ since, until, agentId } = {}) {
    return axios.get(`${this.url}/calibration_queue`, {
      params: { since, until, agent_id: agentId },
    });
  }

  getCoaching({ agentId, since, until }) {
    return axios.post(`${this.url}/coaching`, {
      agent_id: agentId,
      since,
      until,
    });
  }
}

export default new CallAnalysesAPI();
