const test = require('node:test');
const assert = require('node:assert/strict');
const { createAiChatService } = require('../src/services/ai-chat.service');

const userId = 'c0d0a000-0000-4000-8000-000000000001';
const conversationId = 'c0d0a000-0000-4000-8000-000000000002';
const messageId = 'c0d0a000-0000-4000-8000-000000000003';

function makePrisma({ existingConversation = null } = {}) {
  const conversations = new Map(
    existingConversation ? [[existingConversation.id, existingConversation]] : [],
  );
  const messages = new Map();
  const transaction = {
    aiChatConversation: {
      async findUnique({ where }) {
        return conversations.get(where.id) || null;
      },
      async create({ data }) {
        conversations.set(data.id, data);
        return data;
      },
      async update({ where, data }) {
        const updated = { ...conversations.get(where.id), ...data };
        conversations.set(where.id, updated);
        return updated;
      },
      async deleteMany({ where }) {
        const conversation = conversations.get(where.id);
        if (conversation?.userId === where.userId) {
          conversations.delete(where.id);
          for (const [id, message] of messages) {
            if (message.conversationId === where.id) messages.delete(id);
          }
          return { count: 1 };
        }
        return { count: 0 };
      },
    },
    aiChatMessage: {
      async findMany({ where }) {
        return (where.id.in || [])
          .filter((id) => messages.has(id))
          .map((id) => messages.get(id));
      },
      async createMany({ data }) {
        for (const message of data) {
          if (!messages.has(message.id)) messages.set(message.id, message);
        }
      },
    },
  };
  return {
    conversations,
    messages,
    async $transaction(callback) {
      return callback(transaction);
    },
    aiChatConversation: {
      async findMany({ where }) {
        return [...conversations.values()]
          .filter((conversation) => conversation.userId === where.userId)
          .map((conversation) => ({
            ...conversation,
            messages: [...messages.values()].filter(
              (message) => message.conversationId === conversation.id,
            ),
          }));
      },
    },
  };
}

function chatPayload(overrides = {}) {
  return {
    conversation: {
      id: conversationId,
      title: 'Physics question',
      createdAt: '2026-12-09T08:00:00.000Z',
      updatedAt: '2026-12-09T08:01:00.000Z',
    },
    messages: [{
      id: messageId,
      role: 'user',
      content: 'Explain vectors',
      citations: [],
      createdAt: '2026-12-09T08:01:00.000Z',
    }],
    ...overrides,
  };
}

test('sync persists chats under the authenticated account and returns messages', async () => {
  const prisma = makePrisma();
  const service = createAiChatService({ prisma });

  const result = await service.sync({
    userId,
    chats: [chatPayload({ userId: 'attacker-controlled-user-id' })],
  });

  assert.equal(prisma.conversations.get(conversationId).userId, userId);
  assert.equal(prisma.messages.get(messageId).content, 'Explain vectors');
  assert.equal(result.chats.length, 1);
  assert.equal(result.chats[0].messages[0].id, messageId);
});

test('sync rejects a conversation owned by a different user', async () => {
  const prisma = makePrisma({
    existingConversation: {
      id: conversationId,
      userId: 'c0d0a000-0000-4000-8000-000000000099',
      title: 'Private chat',
      updatedAt: new Date('2026-12-09T08:01:00.000Z'),
    },
  });
  const service = createAiChatService({ prisma });

  await assert.rejects(
    service.sync({ userId, chats: [chatPayload()] }),
    { status: 403 },
  );
});

test('sync rejects invalid message payloads', async () => {
  const service = createAiChatService({ prisma: makePrisma() });

  await assert.rejects(
    service.sync({
      userId,
      chats: [chatPayload({
        messages: [{ ...chatPayload().messages[0], role: 'system' }],
      })],
    }),
    { status: 400 },
  );
});

test('sync deletes only conversations owned by the authenticated user', async () => {
  const prisma = makePrisma({
    existingConversation: {
      id: conversationId,
      userId,
      title: 'Old chat',
      updatedAt: new Date('2026-12-09T08:01:00.000Z'),
    },
  });
  const service = createAiChatService({ prisma });

  const result = await service.sync({
    userId,
    chats: [],
    deletedConversationIds: [conversationId],
  });

  assert.equal(prisma.conversations.has(conversationId), false);
  assert.equal(result.chats.length, 0);
});
