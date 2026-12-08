/* global axios */
import ApiClient from '../ApiClient';

class CaptainDevelopments extends ApiClient {
  constructor() {
    super('captain/developments', { accountScoped: true });
  }

  availableBots() {
    return axios.get(`${this.url}/available_bots`);
  }

  resync(id) {
    return axios.post(`${this.url}/${id}/resync`);
  }

  goLive(id) {
    return axios.post(`${this.url}/${id}/go_live`);
  }

  rollback(id) {
    return axios.post(`${this.url}/${id}/rollback`);
  }
}

export default new CaptainDevelopments();
