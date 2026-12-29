import {basePath} from './app/site.mjs';

export default {output:'export',trailingSlash:true,...(basePath&&{basePath})};
