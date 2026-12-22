import { defineConfig } from 'vite';

const [owner, repositoryName] = process.env.GITHUB_REPOSITORY?.split('/') || [];
const githubPagesBase = repositoryName && repositoryName !== `${owner}.github.io`
  ? `/${repositoryName}/`
  : '/';

export default defineConfig({
  base: process.env.VITE_BASE_PATH || (process.env.GITHUB_ACTIONS ? githubPagesBase : '/'),
});